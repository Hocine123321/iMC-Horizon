// Prepares the game folder on the phone with no Java: horizon-prepare's `assemble` over the jars
// the downloader fetched and the tables pack (docs/superpowers/specs/2026-12-15-prepare-on-phone-design.md).
// The Rust side is `horizon_ios_assemble` in horizon/platform/ios-bridge.
//
// One run at a time. The work runs on a background queue; progress and completion come back on the
// main thread. A stop (`cancel`) takes effect between steps and leaves the folder unprepared: the
// manifest is written last, so a stop, a failure or the app being killed never leaves a folder that
// looks prepared.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface HZAssembler : NSObject

// `root` is a writable working folder (research-lock.json is written into it), `tables` the verified
// pack, `gameDir` the downloader's launcher-layout folder, `output` where the game folder goes,
// `freeBytes` the free space there (0 when unknown). `progress` gets the fraction done and a line of
// text (empty when it is only the fraction). `completion` gets nil on success, else the reason; a
// stop reads "Stopped".
+ (void)assembleWithRoot:(NSString *)root
                  tables:(NSString *)tables
                 gameDir:(NSString *)gameDir
                  output:(NSString *)output
               freeBytes:(uint64_t)freeBytes
                progress:(void (^)(double fraction, NSString *line))progress
              completion:(void (^)(NSString *_Nullable error))completion;

// Stops a running assemble at its next step. Safe from any thread; does nothing when none runs.
+ (void)cancel;

@end

NS_ASSUME_NONNULL_END
