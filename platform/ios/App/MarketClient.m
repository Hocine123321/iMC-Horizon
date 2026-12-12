#import "MarketClient.h"
#import <CommonCrypto/CommonDigest.h>

// Two catalogues, tried in this order, then the cached copy. Either host has been unpublished
// within the last week (checked 2026-12-11):
//   1. Horizon's signed registry list. The payload names the SHA-256 and size of the index,
//      which is fetched as objects/<sha256> from a base on dl.playhorizon.dev. The signature
//      bytes are not checked; the size and the SHA-256 are.
//   2. The registry's GitHub Pages index (schema 1), the same document the list pins.
// https://dl.playhorizon.dev/mods/index.json answers 404 and is not read.
static NSString *const kRegistryListURL = @"https://dl.playhorizon.dev/dist/registry.json";
static NSString *const kPagesIndexURL = @"https://horizon-rust.github.io/horizon-mods/index.json";
static NSString *const kCacheName = @"horizon-index.json";

static NSString *Where(NSURL *url) {
    return [NSString stringWithFormat:@"%@%@", url.host ?: @"", url.path ?: @""];
}

static NSString *JoinWhy(NSArray<NSString *> *parts) {
    NSMutableArray *out = [NSMutableArray new];
    for (NSString *s in parts) {
        if (!s.length || [out containsObject:s]) continue;
        [out addObject:s];
    }
    return out.count ? [out componentsJoinedByString:@" "] : nil;
}

static NSString *HexSHA256(NSData *data) {
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    const unsigned char *bytes = data.bytes;
    NSUInteger left = data.length;
    while (left) {
        NSUInteger n = left > (1u << 16) ? (1u << 16) : left;
        CC_SHA256_Update(&ctx, bytes, (CC_LONG)n);
        bytes += n;
        left -= n;
    }
    unsigned char out[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(out, &ctx);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", out[i]];
    return hex;
}

static BOOL HTTPSHost(NSURL *url, NSString *host) {
    return url && [url.scheme.lowercaseString isEqualToString:@"https"] &&
        [url.host.lowercaseString isEqualToString:host.lowercaseString];
}

@implementation HZMarketResult
@end

@interface HZMarketClient ()
@property (copy) NSString *dir;
@property (strong) NSURLSession *session;
@end

@implementation HZMarketClient

+ (NSString *)indexURL { return kRegistryListURL; }
+ (NSTimeInterval)freshSeconds { return 600; }

- (instancetype)initWithCacheDirectory:(NSString *)cacheDirectory {
    if ((self = [super init])) {
        _dir = [cacheDirectory copy];
        NSURLSessionConfiguration *cfg = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        cfg.timeoutIntervalForRequest = 20;
        cfg.timeoutIntervalForResource = 60;
        cfg.HTTPCookieStorage = nil;
        cfg.URLCredentialStorage = nil;
        cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        _session = [NSURLSession sessionWithConfiguration:cfg];
    }
    return self;
}

- (NSString *)cachePath { return [self.dir stringByAppendingPathComponent:kCacheName]; }

// The saved copy and when it was saved, if it still parses (a damaged cache is treated as none).
- (HZMarketIndex *)readCache:(NSDate **)when {
    NSData *d = [NSData dataWithContentsOfFile:[self cachePath]];
    if (!d) return nil;
    HZMarketIndex *ix = [HZMarketIndex parse:d error:nil];
    if (ix && when) *when = [[NSFileManager defaultManager] attributesOfItemAtPath:[self cachePath] error:nil].fileModificationDate;
    return ix;
}

- (void)loadForce:(BOOL)force completion:(void (^)(HZMarketResult *))done {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        HZMarketResult *r = [self load:force];
        dispatch_async(dispatch_get_main_queue(), ^{ done(r); });
    });
}

// Always off the main thread (it waits for the network).
- (HZMarketResult *)load:(BOOL)force {
    HZMarketResult *r = [HZMarketResult new];
    NSDate *when = nil;
    HZMarketIndex *cached = [self readCache:&when];
    if (cached && !force && when && [[NSDate date] timeIntervalSinceDate:when] >= 0 &&
        [[NSDate date] timeIntervalSinceDate:when] < [HZMarketClient freshSeconds]) {
        r.index = cached; r.source = HZMarketCached; r.fetched = when;
        return r;
    }

    NSMutableArray<NSString *> *whys = [NSMutableArray new];
    NSString *bad = nil;
    NSData *body = [self fetchSigned:whys];
    HZMarketIndex *fresh = body ? [HZMarketIndex parse:body error:&bad] : nil;
    if (!fresh && bad.length) [whys addObject:bad];
    if (!fresh) {
        bad = nil;
        body = [self fetchPages:whys];
        fresh = body ? [HZMarketIndex parse:body error:&bad] : nil;
        if (!fresh && bad.length) [whys addObject:bad];
    }
    if (fresh) {
        // Parsed and checked: only now does it replace the cache (atomically, so a crash leaves the old file).
        [[NSFileManager defaultManager] createDirectoryAtPath:self.dir withIntermediateDirectories:YES attributes:nil error:nil];
        [body writeToFile:[self cachePath] atomically:YES];
        r.index = fresh; r.source = HZMarketFresh; r.fetched = [NSDate date];
        return r;
    }
    // Neither source could be used: fall back to the older copy, and say why.
    NSString *why = JoinWhy(whys);
    if (cached) {
        r.index = cached; r.source = HZMarketOffline; r.fetched = when; r.error = why;
        return r;
    }
    r.error = why ?: @"The Marketplace could not be loaded.";
    return r;
}

// The index the signed registry list pins, or nil with a reason appended to `whys`.
- (NSData *)fetchSigned:(NSMutableArray<NSString *> *)whys {
    NSString *why = nil;
    NSURL *listURL = [NSURL URLWithString:kRegistryListURL];
    NSData *envelope = [self get:listURL maxBytes:[HZMarketIndex maxRegistryListBytes] why:&why];
    if (!envelope) { if (why.length) [whys addObject:why]; return nil; }
    HZMarketPin *pin = [HZMarketIndex pinFromRegistryList:envelope error:&why];
    if (!pin) { if (why.length) [whys addObject:why]; return nil; }
    for (NSString *s in pin.urls) {
        NSURL *u = [NSURL URLWithString:s];
        if (!HTTPSHost(u, @"dl.playhorizon.dev")) {
            [whys addObject:@"The registry list names an index this app will not fetch."];
            continue;
        }
        why = nil;
        NSData *body = [self get:u maxBytes:[HZMarketIndex maxIndexBytes] why:&why];
        if (!body) { if (why.length) [whys addObject:why]; continue; }
        if (body.length != pin.size || ![HexSHA256(body) isEqualToString:pin.sha256]) {
            [whys addObject:[NSString stringWithFormat:@"The file at %@ is not the index the registry list names.", Where(u)]];
            continue;
        }
        return body;
    }
    return nil;
}

// The GitHub Pages index, schema 1, with no pin of its own. Nil with a reason appended on failure.
- (NSData *)fetchPages:(NSMutableArray<NSString *> *)whys {
    NSString *why = nil;
    NSData *body = [self get:[NSURL URLWithString:kPagesIndexURL] maxBytes:[HZMarketIndex maxIndexBytes] why:&why];
    if (!body && why.length) [whys addObject:why];
    return body;
}

// One GET, refusing a redirect onto another host and anything past `maxBytes`. nil with `why` set on failure.
- (NSData *)get:(NSURL *)url maxBytes:(unsigned long long)maxBytes why:(NSString **)why {
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block NSData *body = nil; __block NSURLResponse *resp = nil; __block NSError *err = nil;
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    // The same agent the file download sends.
    [req setValue:@"iMC-Horizon-iOS (github.com/Hocine123321/iMC-Horizon)" forHTTPHeaderField:@"User-Agent"];
    NSURLSessionDataTask *t = [self.session dataTaskWithRequest:req completionHandler:^(NSData *d, NSURLResponse *response, NSError *e) {
        body = d; resp = response; err = e;
        dispatch_semaphore_signal(done);
    }];
    [t resume];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    if (err) { if (why) *why = @"The Marketplace can't be reached. Check your connection."; return nil; }
    NSURL *finalURL = resp.URL;
    if (!HTTPSHost(finalURL, url.host)) {
        if (why) *why = [NSString stringWithFormat:@"The registry's list was sent to %@, which the app does not use.", finalURL.host ?: @"another address"];
        return nil;
    }
    NSInteger status = [resp isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)resp).statusCode : 0;
    if (status != 200) {
        // Say which address, so a moved or unpublished registry can be told from a problem on the phone.
        NSString *where = Where(url);
        if (why) *why = status == 404
            ? [NSString stringWithFormat:@"The registry's list is not at %@ (404). Its address may have moved.", where]
            : [NSString stringWithFormat:@"The registry answered %ld at %@.", (long)status, where];
        return nil;
    }
    if (body.length == 0) { if (why) *why = @"The registry sent nothing."; return nil; }
    if ((unsigned long long)body.length > maxBytes) { if (why) *why = @"The registry's list is bigger than the app will read."; return nil; }
    return body;
}

@end
