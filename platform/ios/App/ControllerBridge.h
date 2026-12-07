// Game controllers for the engine: reads Apple's GameController framework and hands the controller in use to Horizon.
//
// winit gives an iOS app no controller events and gilrs has no iOS backend, so the game could not see a paired Xbox, PlayStation
// or Switch controller at all. This watches GCController: the latest connected controller with an extended gamepad is the one
// played, its buttons, sticks and triggers go to the engine (`horizon_ios_pad_update`, ios-bridge) as the engine's own
// button set, and the engine's vibration comes back (`horizon_ios_pad_next_rumble`) and is played with Core Haptics.
// Everything after that (rebinding, deadzones, look speed, menu cursor, radial menu) is Horizon's own controller code.
#import <Foundation/Foundation.h>

// Call once, early in main(). Safe to call before the engine starts: the engine reads what is written here.
void HZStartControllers(void);

// What the launcher shows (Controls tab): the name of the controller being played, or nil.
NSString *HZCurrentControllerName(void);
