// Shows why the game could not start, in an alert.
//
// The engine draws the reason on its loading screen when it still has a window to draw it on, but a start can fail
// after that screen was handed to the game, or hang until the engine's own deadline. Either way the engine records the
// reason (`horizon_ios_take_failure`) and this watcher, a timer on the main queue, presents it once. Without it a
// failed start is a frozen frame and no word of why.
#import <UIKit/UIKit.h>

extern bool horizon_ios_take_failure(char *out, size_t cap);

static dispatch_source_t gTimer;

// The view controller an alert can be presented from now, or nil while the app has none up yet.
static UIViewController *HZAlertHost(void) {
    UIWindow *host = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (w.isKeyWindow) host = w;
            else if (!host && w.rootViewController) host = w;
        }
    }
    UIViewController *vc = host.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    return vc;
}

void HZWatchForStartFailure(void) {
    if (gTimer) return;
    gTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(gTimer, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), NSEC_PER_SEC, NSEC_PER_SEC / 4);
    dispatch_source_set_event_handler(gTimer, ^{
        UIViewController *vc = HZAlertHost();
        if (!vc) return;     // nothing to present from yet; the reason stays queued in the engine
        char reason[1024];
        if (!horizon_ios_take_failure(reason, sizeof reason)) return;
        NSString *text = [NSString stringWithFormat:@"%s\n\nClose the app and open it again. Settings > Diagnostics > Share the last run has the details.", reason];
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"The game could not start"
                                                                       message:text
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [vc presentViewController:alert animated:YES completion:nil];
    });
    dispatch_resume(gTimer);
}
