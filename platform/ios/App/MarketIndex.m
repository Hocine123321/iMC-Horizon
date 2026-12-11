#import "MarketIndex.h"

static NSString *const kFileHost = @"https://github.com/horizon-rust/horizon-mods/releases/download/";
static NSString *const kImageHost = @"https://horizon-rust.github.io/horizon-mods/";
// The mirror that serves the signed registry list's files and pages. A base in that list is
// followed only under this origin (the signature on the list is not checked in this app).
static NSString *const kListOrigin = @"https://dl.playhorizon.dev/";
static NSString *const kMirrorBase = @"https://dl.playhorizon.dev/mods";
static NSString *const kMirrorFileHost = @"https://dl.playhorizon.dev/mods/releases/";
static NSString *const kMirrorImageHost = @"https://dl.playhorizon.dev/mods/pages/";
static NSString *const kProjectPage = @"https://playhorizon.dev/mods/";
static const NSUInteger kMaxScreenshots = 8;
static const NSUInteger kSchema = 1;

@implementation HZMarketFile
@end
@implementation HZMarketVersion
@end
@implementation HZMarketProject
@end
@implementation HZMarketRevoked
@end
@implementation HZMarketPin
@end

// JSON accessors that never throw: a wrong type reads as absent.
static NSString *JText(id d, NSString *k) {
    id v = [d isKindOfClass:NSDictionary.class] ? d[k] : nil;
    return [v isKindOfClass:NSString.class] ? v : nil;
}
static NSArray *JList(id d, NSString *k) {
    id v = [d isKindOfClass:NSDictionary.class] ? d[k] : nil;
    return [v isKindOfClass:NSArray.class] ? v : nil;
}
// A whole non-negative number, or -1 when absent or not one (a bool or a fraction is not a count).
static long long JCount(id d, NSString *k) {
    id v = [d isKindOfClass:NSDictionary.class] ? d[k] : nil;
    if (![v isKindOfClass:NSNumber.class]) return -1;
    if (CFGetTypeID((__bridge CFTypeRef)v) == CFBooleanGetTypeID()) return -1;
    double dv = [v doubleValue];
    if (dv < 0 || dv != (double)(long long)dv) return -1;
    return [v longLongValue];
}
static BOOL NoWhitespace(NSString *s) {
    return [s rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location == NSNotFound;
}

@implementation HZMarketIndex

+ (unsigned long long)maxFileBytes { return 64ull << 20; }
+ (unsigned long long)maxIndexBytes { return 16ull << 20; }
+ (unsigned long long)maxRegistryListBytes { return 4ull << 20; }

+ (BOOL)isValidProjectId:(NSString *)s {
    if (s.length < 1 || s.length > 64) return NO;
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (!((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_')) return NO;
    }
    return YES;
}

+ (BOOL)isPlainFileName:(NSString *)s {
    if (s.length < 1 || s.length > 128 || [s hasPrefix:@"."]) return NO;
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        BOOL ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '.' || c == '_' || c == '-' || c == '+';
        if (!ok) return NO;
    }
    return YES;
}

+ (BOOL)isLowerHex64:(NSString *)s {
    if (s.length != 64) return NO;
    for (NSUInteger i = 0; i < 64; i++) {
        unichar c = [s characterAtIndex:i];
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return NO;
    }
    return YES;
}

// A release asset: <host><tag>/<name>, each part plain, nothing else after it.
+ (BOOL)releaseURL:(NSString *)url host:(NSString *)host {
    if (![url hasPrefix:host] || !NoWhitespace(url)) return NO;
    NSArray *parts = [[url substringFromIndex:host.length] componentsSeparatedByString:@"/"];
    if (parts.count != 2) return NO;
    for (NSString *p in parts) {
        if (p.length == 0 || [p isEqualToString:@"."] || [p isEqualToString:@".."]) return NO;
        for (NSUInteger i = 0; i < p.length; i++) {
            unichar c = [p characterAtIndex:i];
            BOOL ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '.' || c == '_' || c == '-' || c == '+' || c == '%';
            if (!ok) return NO;
        }
    }
    return YES;
}

+ (BOOL)isRegistryFileURL:(NSString *)url {
    return [self releaseURL:url host:kFileHost] || [self releaseURL:url host:kMirrorFileHost];
}

// `?v=<8 to 64 lowercase hex>` is the registry's cache buster. Any other query, or a fragment, is refused.
+ (BOOL)cacheBuster:(NSString *)query {
    if (query.length < 10 || query.length > 66 || ![query hasPrefix:@"v="]) return NO;
    NSString *token = [query substringFromIndex:2];
    if (token.length < 8 || token.length > 64) return NO;
    for (NSUInteger i = 0; i < token.length; i++) {
        unichar c = [token characterAtIndex:i];
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return NO;
    }
    return YES;
}

+ (BOOL)imageURL:(NSString *)url host:(NSString *)host {
    if (![url hasPrefix:host] || !NoWhitespace(url) || url.length == host.length) return NO;
    NSString *rest = [url substringFromIndex:host.length];
    if ([rest containsString:@"\\"] || [rest containsString:@"#"]) return NO;
    NSString *path = rest;
    NSRange q = [rest rangeOfString:@"?"];
    if (q.location != NSNotFound) {
        if ([rest rangeOfString:@"?" options:0 range:NSMakeRange(q.location + 1, rest.length - (q.location + 1))].location != NSNotFound) return NO;
        if (![self cacheBuster:[rest substringFromIndex:q.location + 1]]) return NO;
        path = [rest substringToIndex:q.location];
    }
    if (!path.length || [path containsString:@".."]) return NO;
    // The query is already stripped, so the extension is the file's own (".png" alone has none).
    NSString *ext = path.pathExtension.lowercaseString;
    return [ext isEqualToString:@"png"] || [ext isEqualToString:@"jpg"] || [ext isEqualToString:@"jpeg"];
}

+ (BOOL)isRegistryImageURL:(NSString *)url {
    return [self imageURL:url host:kImageHost] || [self imageURL:url host:kMirrorImageHost];
}

+ (NSString *)extensionForKind:(NSString *)kind {
    if ([kind isEqualToString:@"mod"]) return @"hmod";
    if ([kind isEqualToString:@"native-mod"]) return @"hnmod";
    if ([kind isEqualToString:@"modpack"]) return @"hpack";
    if ([kind isEqualToString:@"shader"]) return @"hshader";
    if ([kind isEqualToString:@"resourcepack"] || [kind isEqualToString:@"shaderpack"] || [kind isEqualToString:@"datapack"]) return @"zip";
    return nil;
}

+ (HZMarketSupport)supportForKind:(NSString *)kind {
    if ([kind isEqualToString:@"mod"] || [kind isEqualToString:@"resourcepack"] || [kind isEqualToString:@"shader"]) return HZMarketInstallable;
    if ([kind isEqualToString:@"native-mod"]) return HZMarketNeedsDesktop;
    return HZMarketNotYet;
}

// Parsing one project; returns nil with `bad` set on a rule violation.
+ (HZMarketProject *)projectFrom:(id)d bad:(NSString **)bad {
    NSString *pid = JText(d, @"id");
    if (!pid || ![self isValidProjectId:pid]) { *bad = [NSString stringWithFormat:@"project id %@ is not [a-z0-9_]{1,64}", pid ?: @"(missing)"]; return nil; }
    #define FAIL(...) do { *bad = [NSString stringWithFormat:@"%@: %@", pid, [NSString stringWithFormat:__VA_ARGS__]]; return nil; } while (0)
    NSString *kind = JText(d, @"kind"), *name = JText(d, @"name"), *license = JText(d, @"license"), *source = JText(d, @"source");
    if (!kind.length) FAIL(@"no kind");
    if (![name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length ||
        ![license stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) FAIL(@"needs a name and a licence");
    if (![source hasPrefix:@"https://"] || source.length == 8 || !NoWhitespace(source)) FAIL(@"source is not an https:// address");

    HZMarketProject *p = [HZMarketProject new];
    p.projectId = pid; p.kind = kind; p.name = name; p.license = license; p.source = source;
    p.summary = JText(d, @"summary") ?: @"";
    p.details = JText(d, @"description") ?: @"";
    NSMutableArray *authors = [NSMutableArray new];
    for (id a in JList(d, @"authors") ?: @[]) if ([a isKindOfClass:NSString.class]) [authors addObject:a];
    p.authors = authors;
    NSMutableArray *cats = [NSMutableArray new];
    for (id c in JList(d, @"categories") ?: @[]) if ([c isKindOfClass:NSString.class]) [cats addObject:c];
    p.categories = cats;

    // Images are not required for a project to be listed, so a bad address drops the image instead
    // of the project (the desktop likewise only needs them to be https; here they must also be the
    // registry's own site, since the phone loads them without asking).
    NSString *icon = JText(d, @"icon");
    if (icon) {
        if (![icon hasPrefix:@"https://"] || !NoWhitespace(icon)) FAIL(@"icon is not an https:// address");
        p.icon = [self isRegistryImageURL:icon] ? icon : nil;
    }
    NSArray *shots = JList(d, @"screenshots") ?: @[];
    if (shots.count > kMaxScreenshots) FAIL(@"%lu screenshots, at most %lu", (unsigned long)shots.count, (unsigned long)kMaxScreenshots);
    NSMutableArray *okShots = [NSMutableArray new];
    for (id s in shots) {
        if (![s isKindOfClass:NSString.class] || ![s hasPrefix:@"https://"] || !NoWhitespace(s)) FAIL(@"a screenshot is not an https:// address");
        if ([self isRegistryImageURL:s]) [okShots addObject:s];
    }
    p.screenshots = okShots;
    NSString *key = JText(d, @"key");
    p.key = key.length ? key : nil;
    long long dl = JCount(d, @"downloads"), st = JCount(d, @"stars");
    p.downloads = dl > 0 ? (unsigned long long)dl : 0;
    p.stars = st > 0 ? (unsigned long long)st : 0;
    p.support = [self supportForKind:kind];

    NSArray *versions = JList(d, @"versions");
    if (!versions.count) FAIL(@"has no version");
    NSString *ext = [self extensionForKind:kind];
    NSMutableArray<HZMarketVersion *> *out = [NSMutableArray new];
    NSMutableSet *seen = [NSMutableSet new];
    for (id vd in versions) {
        NSString *vs = JText(vd, @"version");
        if (!vs.length || ![vs stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length || [seen containsObject:vs]) FAIL(@"empty or repeated version");
        [seen addObject:vs];
        #define VFAIL(...) do { *bad = [NSString stringWithFormat:@"%@ %@: %@", pid, vs, [NSString stringWithFormat:__VA_ARGS__]]; return nil; } while (0)
        id fd = [vd isKindOfClass:NSDictionary.class] ? vd[@"file"] : nil;
        NSString *fname = JText(fd, @"name"), *furl = JText(fd, @"url"), *fsha = JText(fd, @"sha256"), *fsig = JText(fd, @"signature");
        long long fsize = JCount(fd, @"size");
        // A native mod is a .hmod since the registry's cutover to source packages (it was a .hnmod before): either is listed.
        BOOL nativeHmod = [kind isEqualToString:@"native-mod"] && [fname hasSuffix:@".hmod"];
        if (!fname || ![self isPlainFileName:fname] || (ext && !nativeHmod && ![fname hasSuffix:[@"." stringByAppendingString:ext]])) VFAIL(@"%@ is not a plain file name for a %@", fname ?: @"(missing)", kind);
        // https for every kind (the desktop's rule); the registry's release host for the kinds the
        // phone can install (the phone's own, stricter rule). A native mod is only listed.
        if (!furl || ![furl hasPrefix:@"https://"] || !NoWhitespace(furl)) VFAIL(@"the file address is not https://");
        if (p.support == HZMarketInstallable && ![self isRegistryFileURL:furl]) VFAIL(@"the file is not on the registry's release host");
        if (!fsha || ![self isLowerHex64:fsha]) VFAIL(@"not a lowercase hex SHA-256");
        if (fsize <= 0 || (unsigned long long)fsize > [self maxFileBytes]) VFAIL(@"size is not 1 byte to 64 MiB");
        if (p.key && !fsig) VFAIL(@"unsigned, but the project has a key");
        if (!p.key && fsig) VFAIL(@"signed, but the project has no key");
        HZMarketFile *f = [HZMarketFile new];
        f.name = fname; f.url = furl; f.size = (unsigned long long)fsize; f.sha256 = fsha; f.signature = fsig;
        HZMarketVersion *v = [HZMarketVersion new];
        v.version = vs; v.file = f;
        v.game = JText(vd, @"game") ?: @"";
        v.published = JText(vd, @"published") ?: @"";
        v.changelog = JText(vd, @"changelog") ?: @"";
        [out addObject:v];
        #undef VFAIL
    }
    #undef FAIL
    p.versions = out;
    return p;
}

// One path component, percent-encoded the way the desktop fills a registry base: letters, digits
// and -_.@+ stay, and anything else becomes %HH, so the pin cannot add a slash or a query.
+ (NSString *)encodeComponent:(NSString *)text {
    NSData *bytes = [text dataUsingEncoding:NSUTF8StringEncoding];
    if (!bytes.length) return @"";
    const unsigned char *b = bytes.bytes;
    NSMutableString *out = [NSMutableString stringWithCapacity:bytes.length];
    for (NSUInteger i = 0; i < bytes.length; i++) {
        unsigned char c = b[i];
        BOOL ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.' || c == '@' || c == '+';
        if (ok) [out appendFormat:@"%c", c];
        else [out appendFormat:@"%%%02X", c];
    }
    return out;
}

// https://dl.playhorizon.dev/... with {tag} and {file} each once, and no way to leave that host.
+ (BOOL)allowedRegistryBase:(NSString *)base {
    if (![base hasPrefix:kListOrigin] || !NoWhitespace(base)) return NO;
    if ([base containsString:@".."] || [base containsString:@"\\"] || [base containsString:@"?"] || [base containsString:@"#"] || [base containsString:@"@"]) return NO;
    if ([[base componentsSeparatedByString:@"{tag}"] count] != 2) return NO;
    if ([[base componentsSeparatedByString:@"{file}"] count] != 2) return NO;
    return YES;
}

+ (NSString *)fillBase:(NSString *)base tag:(NSString *)tag file:(NSString *)file {
    NSString *filled = [base stringByReplacingOccurrencesOfString:@"{tag}" withString:[self encodeComponent:tag]];
    return [filled stringByReplacingOccurrencesOfString:@"{file}" withString:[self encodeComponent:file]];
}

+ (HZMarketPin *)pinFromRegistryList:(NSData *)json error:(NSString **)error {
    #define PINFAIL(msg) do { if (error) *error = (msg); return nil; } while (0)
    if (json.length == 0) PINFAIL(@"The registry sent nothing.");
    if (json.length > [self maxRegistryListBytes]) PINFAIL(@"The registry's list is bigger than the app will read.");
    id envelope = [NSJSONSerialization JSONObjectWithData:json options:0 error:nil];
    if (![envelope isKindOfClass:NSDictionary.class]) PINFAIL(@"That is not a signed registry list.");
    NSString *payload = JText(envelope, @"payload");
    NSArray *sigs = JList(envelope, @"signatures");
    if (!payload.length || !sigs.count || sigs.count > 16) PINFAIL(@"That is not a signed registry list.");
    for (id s in sigs) if (![s isKindOfClass:NSString.class] || ![s length]) PINFAIL(@"That is not a signed registry list.");
    NSData *raw = [[NSData alloc] initWithBase64EncodedString:payload options:0];
    if (!raw.length) PINFAIL(@"That is not a signed registry list.");
    id root = [NSJSONSerialization JSONObjectWithData:raw options:0 error:nil];
    if (![root isKindOfClass:NSDictionary.class]) PINFAIL(@"That is not a signed registry list.");
    long long format = JCount(root, @"format");
    if (format < 0) PINFAIL(@"That is not a signed registry list.");
    if ((unsigned long long)format > 2) PINFAIL(@"The registry list uses a newer format than this app reads. Update the app.");
    if (format != 2) PINFAIL(@"That is not a signed registry list.");
    if (![JText(root, @"role") isEqualToString:@"registry"]) PINFAIL(@"That is not a registry list.");
    id index = [root isKindOfClass:NSDictionary.class] ? root[@"index"] : nil;
    NSString *sha = JText(index, @"sha256");
    long long size = JCount(index, @"size");
    if (![self isLowerHex64:sha] || size <= 0 || (unsigned long long)size > [self maxIndexBytes]) PINFAIL(@"The registry list names an index this app will not fetch.");
    NSArray *bases = JList(root, @"bases");
    if (!bases.count) PINFAIL(@"The registry list names a base this app will not use.");
    NSMutableArray<NSString *> *urls = [NSMutableArray new];
    for (id b in bases) {
        if (![b isKindOfClass:NSString.class] || ![self allowedRegistryBase:b]) PINFAIL(@"The registry list names a base this app will not use.");
        [urls addObject:[self fillBase:b tag:@"objects" file:sha]];
    }
    HZMarketPin *pin = [HZMarketPin new];
    pin.sha256 = sha;
    pin.size = (unsigned long long)size;
    pin.urls = urls;
    return pin;
    #undef PINFAIL
}

// The older flat catalogue (one record per project, not schema 1). A cached copy can still be this
// shape. Turn it into the schema the checks below already know. A record that fails those checks
// still fails the whole list. The app no longer fetches this catalogue: that address answers 404.
+ (NSDictionary *)schema1FromMirror:(NSDictionary *)root {
    NSMutableArray *projects = [NSMutableArray new];
    for (id md in JList(root, @"mods") ?: @[]) {
        NSString *pid = JText(md, @"id") ?: @"";
        NSString *ver = JText(md, @"version") ?: @"";
        NSString *fname = JText(md, @"file") ?: @"";
        NSString *sha = JText(md, @"sha256") ?: @"";
        id size = [md isKindOfClass:NSDictionary.class] ? md[@"size"] : nil;
        NSString *url = [NSString stringWithFormat:@"%@%@-%@/%@", kMirrorFileHost, pid, ver, fname];
        // key is the project's minisign public key; signature is the file's minisign text. Both have to
        // reach the checks below. Dropping them makes a signed mod look unsigned, so the installer
        // records it as Unsigned instead of refusing it.
        NSMutableDictionary *file = [@{@"name": fname, @"url": url, @"sha256": sha, @"size": size ?: @0} mutableCopy];
        NSString *sig = JText(md, @"signature");
        if (sig.length) file[@"signature"] = sig;
        NSMutableDictionary *project = [@{
            @"id": pid,
            @"kind": JText(md, @"kind") ?: @"",
            @"name": JText(md, @"name") ?: @"",
            @"license": JText(md, @"license") ?: @"",
            @"source": [kProjectPage stringByAppendingString:pid],
            @"summary": JText(md, @"summary") ?: @"",
            @"description": @"",
            @"icon": [NSString stringWithFormat:@"%@icons/%@.png", kMirrorImageHost, pid],
            @"authors": JList(md, @"authors") ?: @[],
            @"categories": JList(md, @"categories") ?: @[],
            @"versions": @[@{
                @"version": ver,
                @"game": JText(md, @"game") ?: @"",
                @"published": JText(md, @"published") ?: @"",
                @"changelog": @"",
                @"file": file,
            }],
        } mutableCopy];
        NSString *key = JText(md, @"key");
        if (key.length) project[@"key"] = key;
        [projects addObject:project];
    }
    NSMutableArray *revoked = [NSMutableArray new];
    for (id rid in JList(root, @"skipped_revoked") ?: @[]) {
        if ([rid isKindOfClass:NSString.class] && [rid length]) [revoked addObject:@{@"id": rid, @"reason": @"revoked"}];
    }
    return @{@"schema": @1, @"generated": JText(root, @"generated_at") ?: @"", @"projects": projects, @"revoked": revoked};
}

+ (HZMarketIndex *)parse:(NSData *)json error:(NSString **)error {
    #define REFUSE(msg) do { if (error) *error = (msg); return nil; } while (0)
    if (json.length == 0) REFUSE(@"The registry sent nothing.");
    if (json.length > [self maxIndexBytes]) REFUSE(@"The registry's list is bigger than the app will read.");
    id root = [NSJSONSerialization JSONObjectWithData:json options:0 error:nil];
    if (![root isKindOfClass:NSDictionary.class]) REFUSE(@"That is not a mod index.");
    if (JCount(root, @"schema") < 0 && JList(root, @"mods") && [JText(root, @"mirror_base") isEqualToString:kMirrorBase])
        root = [self schema1FromMirror:root];
    long long schema = JCount(root, @"schema");
    if (schema < 0) REFUSE(@"That is not a mod index.");
    if ((unsigned long long)schema > kSchema) REFUSE(@"The registry uses a newer format than this app reads. Update the app.");
    NSArray *projects = JList(root, @"projects");
    if (!projects) REFUSE(@"That is not a mod index.");

    NSMutableArray<HZMarketProject *> *out = [NSMutableArray new];
    NSMutableSet *ids = [NSMutableSet new];
    for (id pd in projects) {
        NSString *bad = nil;
        HZMarketProject *p = [self projectFrom:pd bad:&bad];
        if (!p) REFUSE(([NSString stringWithFormat:@"The registry's list failed a check (%@).", bad]));
        if ([ids containsObject:p.projectId]) REFUSE(([NSString stringWithFormat:@"The registry's list failed a check (%@ is listed twice).", p.projectId]));
        [ids addObject:p.projectId];
        [out addObject:p];
    }
    NSMutableArray<HZMarketRevoked *> *rev = [NSMutableArray new];
    for (id rd in JList(root, @"revoked") ?: @[]) {
        NSString *rid = JText(rd, @"id"), *sha = JText(rd, @"sha256");
        if (!rid.length) continue;
        if (sha && ![self isLowerHex64:sha]) REFUSE(([NSString stringWithFormat:@"The registry's list failed a check (revoked %@ has a bad SHA-256).", rid]));
        HZMarketRevoked *r = [HZMarketRevoked new];
        r.projectId = rid; r.sha256 = sha; r.reason = JText(rd, @"reason") ?: @""; r.date = JText(rd, @"date") ?: @"";
        [rev addObject:r];
    }
    HZMarketIndex *index = [HZMarketIndex new];
    index.generated = JText(root, @"generated") ?: @"";
    index.projects = out;
    index.revoked = rev;
    return index;
    #undef REFUSE
}

- (HZMarketProject *)projectWithId:(NSString *)projectId {
    for (HZMarketProject *p in self.projects) if ([p.projectId isEqualToString:projectId]) return p;
    return nil;
}

- (HZMarketRevoked *)revocationFor:(NSString *)projectId sha256:(NSString *)sha256 {
    for (HZMarketRevoked *r in self.revoked) {
        if (![r.projectId isEqualToString:projectId]) continue;
        if (!r.sha256) return r;                                        // every version of the project
        if (sha256 && [r.sha256 caseInsensitiveCompare:sha256] == NSOrderedSame) return r;
    }
    return nil;
}

- (HZMarketVersion *)installableVersionOf:(HZMarketProject *)project game:(NSString *)game {
    for (HZMarketVersion *v in project.versions) {
        if ([v.game isEqualToString:game] && ![self revocationFor:project.projectId sha256:v.file.sha256]) return v;
    }
    return nil;
}

@end
