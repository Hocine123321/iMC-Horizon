#import "Assembler.h"

// horizon/platform/ios-bridge, libhorizon_ios_bridge.a. Blocks until done; the reason lands in `error`.
extern bool horizon_ios_assemble(const char *root, const char *tables, const char *game_dir, const char *output,
                                 uint64_t free_bytes, void (*progress)(float, const char *),
                                 char *error, size_t error_cap);
extern void horizon_ios_assemble_cancel(void);

static void (^sProgress)(double, NSString *);
static BOOL sRunning;

// The C callback has no context, so the one running assemble's block is kept here.
static void ReportProgress(float fraction, const char *line) {
    void (^block)(double, NSString *) = sProgress;
    if (!block) return;
    NSString *text = line ? [NSString stringWithUTF8String:line] : @"";
    double value = fraction;
    NSString *shown = text ?: @"";
    dispatch_async(dispatch_get_main_queue(), ^{ block(value, shown); });
}

@implementation HZAssembler

+ (void)assembleWithRoot:(NSString *)root tables:(NSString *)tables gameDir:(NSString *)gameDir
                  output:(NSString *)output freeBytes:(uint64_t)freeBytes
                progress:(void (^)(double, NSString *))progress
              completion:(void (^)(NSString *_Nullable))completion {
    @synchronized (self) {
        if (sRunning) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(@"The game files are already being prepared."); });
            return;
        }
        sRunning = YES;
        sProgress = [progress copy];
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        char error[2048] = {0};
        bool ok = horizon_ios_assemble(root.fileSystemRepresentation, tables.fileSystemRepresentation,
                                       gameDir.fileSystemRepresentation, output.fileSystemRepresentation,
                                       freeBytes, ReportProgress, error, sizeof error);
        NSString *reason = ok ? nil : ([NSString stringWithUTF8String:error] ?: @"The game files could not be prepared.");
        if (!ok && reason.length == 0) reason = @"The game files could not be prepared.";
        @synchronized (self) {
            sRunning = NO;
            sProgress = nil;
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(reason); });
    });
}

+ (void)cancel {
    horizon_ios_assemble_cancel();
}

@end
