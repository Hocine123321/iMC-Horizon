// Stable channel: this build is published as a full release (docs/RELEASE_CHANNEL).
// ProMotion: lets the game draw above 60 frames a second on a phone whose screen can show it (iPhone 13 Pro and later, 120 Hz).
// iOS keeps an app at 60 Hz unless Info.plist has CADisableMinimumFrameDuration (project.yml) and something on screen
// asks for more. The engine draws as fast as Metal presents, so the only thing missing was that ask: a display link
// that does nothing but state the rate the app wants. Launcher setting "highRefresh" (default on).
#import <Foundation/Foundation.h>

// Starts or stops that request, from launcher.txt. Any thread; the link itself lives on the main thread.
void HZApplyRefreshRate(void);
