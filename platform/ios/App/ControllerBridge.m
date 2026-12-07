#import "ControllerBridge.h"
#import <GameController/GameController.h>
#import <CoreHaptics/CoreHaptics.h>
#include <stdbool.h>
#include <stdint.h>

// Exported by libhorizon_ios_bridge.a (horizon/platform/ios-bridge/src/lib.rs).
extern void horizon_ios_pad_connect(int family, const char *name);
extern void horizon_ios_pad_disconnect(void);
extern void horizon_ios_pad_update(uint32_t buttons, float lx, float ly, float rx, float ry, float lt, float rt);
extern bool horizon_ios_pad_next_rumble(float *strong, float *weak, uint32_t *millis);

// The engine's buttons as bits (horizon-client-input gamepad::Button): the position on the pad, not the letter printed on it.
enum {
    kSouth = 0, kEast = 1, kWest = 2, kNorth = 3, kLeftBumper = 4, kRightBumper = 5,
    // 6 and 7 are the triggers, which the engine reads from their analog value.
    kSelect = 8, kStart = 9, kLeftStick = 10, kRightStick = 11,
    kDPadUp = 12, kDPadDown = 13, kDPadLeft = 14, kDPadRight = 15,
};

static GCController *gCurrent;
static NSTimer *gRumbleTimer;
static CHHapticEngine *gHaptics;
static NSDate *gRumbleUntil;

// 0 Xbox, 1 PlayStation, 2 Nintendo, 3 of no known maker (the engine's prompts then look like Xbox's).
static int FamilyOf(GCController *c) {
    NSString *s = [[NSString stringWithFormat:@"%@ %@", c.productCategory ?: @"", c.vendorName ?: @""] lowercaseString];
    if ([s containsString:@"dualsense"] || [s containsString:@"dualshock"] || [s containsString:@"playstation"]
        || [s containsString:@"ps5"] || [s containsString:@"ps4"]) return 1;
    if ([s containsString:@"switch"] || [s containsString:@"joy-con"] || [s containsString:@"nintendo"]) return 2;
    if ([s containsString:@"xbox"]) return 0;
    return 3;
}

static NSString *NameOf(GCController *c) {
    return c.vendorName.length ? c.vendorName : (c.productCategory.length ? c.productCategory : @"Controller");
}

// All of the pad's state at once, written to the engine after any change.
static void Push(GCExtendedGamepad *g) {
    uint32_t b = 0;
    if (g.buttonA.pressed) b |= 1u << kSouth;
    if (g.buttonB.pressed) b |= 1u << kEast;
    if (g.buttonX.pressed) b |= 1u << kWest;
    if (g.buttonY.pressed) b |= 1u << kNorth;
    if (g.leftShoulder.pressed) b |= 1u << kLeftBumper;
    if (g.rightShoulder.pressed) b |= 1u << kRightBumper;
    if (g.buttonOptions.pressed) b |= 1u << kSelect;            // nil on a pad without one: not pressed
    if (g.buttonMenu.pressed) b |= 1u << kStart;
    if (g.leftThumbstickButton.pressed) b |= 1u << kLeftStick;
    if (g.rightThumbstickButton.pressed) b |= 1u << kRightStick;
    if (g.dpad.up.pressed) b |= 1u << kDPadUp;
    if (g.dpad.down.pressed) b |= 1u << kDPadDown;
    if (g.dpad.left.pressed) b |= 1u << kDPadLeft;
    if (g.dpad.right.pressed) b |= 1u << kDPadRight;
    horizon_ios_pad_update(b,
                           g.leftThumbstick.xAxis.value, g.leftThumbstick.yAxis.value,
                           g.rightThumbstick.xAxis.value, g.rightThumbstick.yAxis.value,
                           g.leftTrigger.value, g.rightTrigger.value);
}

// --- vibration: the engine queues steps, this plays them one after another ---

static void StopHaptics(void) {
    [gRumbleTimer invalidate]; gRumbleTimer = nil;
    [gHaptics stopWithCompletionHandler:nil]; gHaptics = nil;
    gRumbleUntil = nil;
}

static void PlayStep(float strong, float weak, uint32_t millis) {
    if (!gHaptics || millis == 0) return;
    float intensity = fmaxf(strong, weak);
    if (intensity <= 0.01f) return;
    // The strong motor is the low rumble, the weak one the buzz: how much of the buzz sets the sharpness.
    float sharpness = fminf(1.0f, fmaxf(0.0f, weak / (strong + weak)));
    NSError *error = nil;
    CHHapticEvent *event = [[CHHapticEvent alloc]
        initWithEventType:CHHapticEventTypeHapticContinuous
               parameters:@[[[CHHapticEventParameter alloc] initWithParameterID:CHHapticEventParameterIDHapticIntensity value:fminf(1.0f, intensity)],
                            [[CHHapticEventParameter alloc] initWithParameterID:CHHapticEventParameterIDHapticSharpness value:sharpness]]
             relativeTime:0
                 duration:millis / 1000.0];
    CHHapticPattern *pattern = [[CHHapticPattern alloc] initWithEvents:@[event] parameters:@[] error:&error];
    id<CHHapticPatternPlayer> player = pattern ? [gHaptics createPlayerWithPattern:pattern error:&error] : nil;
    if (player) [player startAtTime:CHHapticTimeImmediate error:&error];
}

static void StartHaptics(GCController *c) {
    StopHaptics();
    NSError *error = nil;
    gHaptics = [c.haptics createEngineWithLocality:GCHapticsLocalityDefault];
    if (!gHaptics) return;
    __weak CHHapticEngine *engine = gHaptics;
    gHaptics.resetHandler = ^{ [engine startAndReturnError:nil]; };
    if (![gHaptics startAndReturnError:&error]) { gHaptics = nil; return; }
    // Thirty times a second is as fast as a step of the engine's shortest vibration (a tick) needs.
    gRumbleTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 / 30 repeats:YES block:^(NSTimer *t) {
        if (gRumbleUntil && [gRumbleUntil timeIntervalSinceNow] > 0) return;   // the last step is still playing
        float strong = 0, weak = 0; uint32_t millis = 0;
        if (horizon_ios_pad_next_rumble(&strong, &weak, &millis)) {
            PlayStep(strong, weak, millis);
            gRumbleUntil = [NSDate dateWithTimeIntervalSinceNow:millis / 1000.0];
        }
    }];
}

// --- which controller is played ---

static void Select(GCController *c) {
    gCurrent = c;
    c.playerIndex = GCControllerPlayerIndex1;
    horizon_ios_pad_connect(FamilyOf(c), NameOf(c).UTF8String);
    c.extendedGamepad.valueChangedHandler = ^(GCExtendedGamepad *pad, GCControllerElement *element) { Push(pad); };
    Push(c.extendedGamepad);
    StartHaptics(c);
}

// The newest controller with an extended gamepad, or none.
static GCController *Best(void) {
    for (GCController *c in [GCController.controllers reverseObjectEnumerator]) if (c.extendedGamepad) return c;
    return nil;
}

NSString *HZCurrentControllerName(void) { return gCurrent ? NameOf(gCurrent) : nil; }

void HZStartControllers(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
        [nc addObserverForName:GCControllerDidConnectNotification object:nil queue:NSOperationQueue.mainQueue
                    usingBlock:^(NSNotification *n) {
            GCController *c = n.object;
            if (c.extendedGamepad) Select(c);   // the one just connected is the one in hand
        }];
        [nc addObserverForName:GCControllerDidDisconnectNotification object:nil queue:NSOperationQueue.mainQueue
                    usingBlock:^(NSNotification *n) {
            if (n.object != gCurrent) return;
            gCurrent = nil;
            StopHaptics();
            horizon_ios_pad_disconnect();
            GCController *other = Best();
            if (other) Select(other);   // another is still connected: it takes over
        }];
        // Controllers that were paired before the app opened.
        GCController *c = Best();
        if (c) Select(c);
    });
}
