#import "RefreshRate.h"
#import "LauncherTheme.h"
#import <UIKit/UIKit.h>

@interface HZRefreshAsk : NSObject
- (void)tick:(CADisplayLink *)link;
@end
@implementation HZRefreshAsk
- (void)tick:(__unused CADisplayLink *)link {}   // the request is the point, not the callback
@end

static CADisplayLink *gAsk;

void HZApplyRefreshRate(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *value = [HZTheme settingFor:@"highRefresh"];
        BOOL want = ![value isEqualToString:@"false"];
        if (!want) { [gAsk invalidate]; gAsk = nil; return; }
        if (gAsk) return;
        NSInteger max = UIScreen.mainScreen.maximumFramesPerSecond;
        if (max <= 60) return;   // a 60 Hz screen: nothing to ask for
        gAsk = [CADisplayLink displayLinkWithTarget:[HZRefreshAsk new] selector:@selector(tick:)];
        if (@available(iOS 15.0, *)) {
            gAsk.preferredFrameRateRange = CAFrameRateRangeMake(60, (float)max, (float)max);
        } else {
            gAsk.preferredFramesPerSecond = max;
        }
        [gAsk addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    });
}
