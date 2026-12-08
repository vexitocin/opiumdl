#import "OPTools.h"

static NSString *const kYtBase = @"https://github.com/yt-dlp/yt-dlp/releases/latest/download/";
static NSString *const kFfBase = @"https://github.com/eugeneware/ffmpeg-static/releases/download/b6.0/";

#pragma mark - Fetcher (tries a list of URLs until one works)

typedef void (^OPFetchDone)(NSString *error);

@interface OPFetcher : NSObject <NSURLSessionDownloadDelegate>
+ (void)fetchFirstOf:(NSArray *)urls
                  to:(NSString *)dest
            progress:(void (^)(double))progress
                done:(OPFetchDone)done;
@end

@implementation OPFetcher {
    NSArray *_urls;
    NSUInteger _index;
    NSString *_dest;
    void (^_progress)(double);
    OPFetchDone _done;
    NSURLSession *_session;
    NSString *_lastError;
    BOOL _moved;
}

+ (void)fetchFirstOf:(NSArray *)urls to:(NSString *)dest progress:(void (^)(double))progress done:(OPFetchDone)done {
    OPFetcher *f = [[OPFetcher alloc] init];
    f->_urls = urls;
    f->_dest = dest;
    f->_progress = progress;
    f->_done = done;
    f->_session = [NSURLSession sessionWithConfiguration:[NSURLSessionConfiguration defaultSessionConfiguration]
                                                delegate:f
                                           delegateQueue:[NSOperationQueue mainQueue]];
    [f startNext];
}

- (void)startNext {
    if (_index >= _urls.count) {
        OPFetchDone d = _done;
        NSString *e = _lastError ? _lastError : @"Download failed.";
        [_session finishTasksAndInvalidate];
        d(e);
        return;
    }
    NSURL *url = [NSURL URLWithString:_urls[_index]];
    _index++;
    _moved = NO;
    [[_session downloadTaskWithURL:url] resume];
}

- (void)URLSession:(NSURLSession *)session
      downloadTask:(NSURLSessionDownloadTask *)downloadTask
      didWriteData:(int64_t)bytesWritten
 totalBytesWritten:(int64_t)totalBytesWritten
totalBytesExpectedToWrite:(int64_t)totalBytesExpectedToWrite {
    if (totalBytesExpectedToWrite > 0 && _progress) {
        _progress((double)totalBytesWritten / (double)totalBytesExpectedToWrite);
    }
}

- (void)URLSession:(NSURLSession *)session
      downloadTask:(NSURLSessionDownloadTask *)downloadTask
didFinishDownloadingToURL:(NSURL *)location {
    NSHTTPURLResponse *r = (NSHTTPURLResponse *)downloadTask.response;
    if ([r isKindOfClass:[NSHTTPURLResponse class]] && r.statusCode >= 400) {
        _lastError = [NSString stringWithFormat:@"The server returned HTTP %ld.", (long)r.statusCode];
        return;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm removeItemAtPath:_dest error:nil];
    NSError *e = nil;
    if ([fm moveItemAtURL:location toURL:[NSURL fileURLWithPath:_dest] error:&e]) {
        _moved = YES;
    } else {
        _lastError = e.localizedDescription;
    }
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if (error) _lastError = error.localizedDescription;
    if (!error && _moved) {
        OPFetchDone d = _done;
        [_session finishTasksAndInvalidate];
        d(nil);
    } else {
        [self startNext];
    }
}

@end

#pragma mark - OPTools

@implementation OPTools

+ (NSString *)managedDir {
    NSArray *dirs = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES);
    NSString *base = dirs.count ? dirs[0] : [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support"];
    return [[base stringByAppendingPathComponent:@"Opium"] stringByAppendingPathComponent:@"bin"];
}

+ (NSArray *)searchDirs {
    return @[[self managedDir],
             [NSHomeDirectory() stringByAppendingPathComponent:@"bin"],
             @"/opt/homebrew/bin", @"/usr/local/bin", @"/opt/local/bin"];
}

+ (NSString *)searchPath {
    NSArray *all = [[self searchDirs] arrayByAddingObjectsFromArray:@[@"/usr/bin", @"/bin", @"/usr/sbin", @"/sbin"]];
    return [all componentsJoinedByString:@":"];
}

+ (NSString *)find:(NSString *)name {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *d in [self searchDirs]) {
        NSString *p = [d stringByAppendingPathComponent:name];
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:p isDirectory:&isDir] && !isDir && [fm isExecutableFileAtPath:p]) return p;
    }
    return nil;
}

+ (NSString *)findYtDlp  { return [self find:@"yt-dlp"]; }
+ (NSString *)findFfmpeg { return [self find:@"ffmpeg"]; }

+ (NSString *)defaultOutputDir {
    NSArray *dirs = NSSearchPathForDirectoriesInDomains(NSDownloadsDirectory, NSUserDomainMask, YES);
    return dirs.count ? dirs[0] : [NSHomeDirectory() stringByAppendingPathComponent:@"Downloads"];
}

+ (BOOL)atLeast10_15 {
    NSProcessInfo *pi = [NSProcessInfo processInfo];
    if (![pi respondsToSelector:@selector(operatingSystemVersion)]) return NO;   // OS X 10.9
    NSOperatingSystemVersion v = [pi operatingSystemVersion];
    return v.majorVersion > 10 || (v.majorVersion == 10 && v.minorVersion >= 15);
}

+ (NSArray *)ytdlpURLs {
    NSString *current = [kYtBase stringByAppendingString:@"yt-dlp_macos"];
    if ([self atLeast10_15]) return @[current];
    // Older systems: try the legacy build first (may not exist any more), then the current one.
    return @[[kYtBase stringByAppendingString:@"yt-dlp_macos_legacy"], current];
}

+ (NSArray *)ffmpegURLs {
#if defined(__arm64__)
    NSString *arch = @"arm64";
#else
    NSString *arch = @"x64";
#endif
    return @[[kFfBase stringByAppendingFormat:@"ffmpeg-darwin-%@.gz", arch],
             [kFfBase stringByAppendingFormat:@"darwin-%@.gz", arch]];
}

+ (int)runSync:(NSString *)path args:(NSArray *)args output:(NSString **)output {
    NSTask *t = [[NSTask alloc] init];
    [t setLaunchPath:path];
    [t setArguments:args];
    NSPipe *pipe = [NSPipe pipe];
    [t setStandardOutput:pipe];
    [t setStandardError:pipe];
    [t setStandardInput:[NSFileHandle fileHandleWithNullDevice]];
    @try {
        [t launch];
    } @catch (NSException *e) {
        if (output) *output = e.reason ? e.reason : @"launch failed";
        return -1;
    }
    NSData *data = [[pipe fileHandleForReading] readDataToEndOfFile];
    [t waitUntilExit];
    if (output) {
        NSString *s = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        *output = s ? s : @"";
    }
    return [t terminationStatus];
}

/// Makes a downloaded binary executable and checks that it actually runs on this macOS.
+ (NSString *)verifyBinary:(NSString *)path versionArg:(NSString *)arg name:(NSString *)name {
    [[NSFileManager defaultManager] setAttributes:@{NSFilePosixPermissions: @(0755)} ofItemAtPath:path error:nil];
    [self runSync:@"/usr/bin/xattr" args:@[@"-d", @"com.apple.quarantine", path] output:nil];
    NSString *out = nil;
    int rc = [self runSync:path args:@[arg] output:&out];
    if (rc != 0) {
        NSString *first = [[out componentsSeparatedByString:@"\n"] firstObject];
        return [NSString stringWithFormat:@"%@ was downloaded but won't run on this Mac. (%@)", name, first ? first : @"unknown error"];
    }
    return nil;
}

+ (void)installForce:(BOOL)force
            progress:(void (^)(NSString *, double))progress
          completion:(void (^)(NSString *))completion {
    NSString *dir = [self managedDir];
    NSError *err = nil;
    if (![[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:&err]) {
        completion([NSString stringWithFormat:@"Couldn't create %@: %@", dir, err.localizedDescription]);
        return;
    }

    BOOL needYt = force || ([self findYtDlp] == nil);
    BOOL needFf = ([self findFfmpeg] == nil);
    if (!needYt && !needFf) { completion(nil); return; }

    void (^doFfmpeg)(void) = ^{
        if (!needFf) { completion(nil); return; }
        NSString *gz  = [dir stringByAppendingPathComponent:@"ffmpeg.gz"];
        NSString *bin = [dir stringByAppendingPathComponent:@"ffmpeg"];
        progress(@"Installing ffmpeg", 0);
        [OPFetcher fetchFirstOf:[self ffmpegURLs] to:gz
                       progress:^(double f) { progress(@"Installing ffmpeg", f); }
                           done:^(NSString *e) {
            if (e) {
                completion([@"Couldn't download ffmpeg: " stringByAppendingString:e]);
                return;
            }
            progress(@"Unpacking ffmpeg", -1);
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                [[NSFileManager defaultManager] removeItemAtPath:bin error:nil];
                NSString *out = nil;
                int rc = [self runSync:@"/usr/bin/gunzip" args:@[@"-f", gz] output:&out];
                NSString *problem = nil;
                if (rc != 0 || ![[NSFileManager defaultManager] fileExistsAtPath:bin]) {
                    problem = [@"Couldn't unpack ffmpeg: " stringByAppendingString:(out ? out : @"")];
                } else {
                    problem = [self verifyBinary:bin versionArg:@"-version" name:@"ffmpeg"];
                }
                dispatch_async(dispatch_get_main_queue(), ^{ completion(problem); });
            });
        }];
    };

    if (!needYt) { doFfmpeg(); return; }

    NSString *tmp = [dir stringByAppendingPathComponent:@"yt-dlp.new"];
    NSString *dst = [dir stringByAppendingPathComponent:@"yt-dlp"];
    progress(@"Installing yt-dlp", 0);
    [OPFetcher fetchFirstOf:[self ytdlpURLs] to:tmp
                   progress:^(double f) { progress(@"Installing yt-dlp", f); }
                       done:^(NSString *e) {
        if (e) {
            completion([@"Couldn't download yt-dlp: " stringByAppendingString:e]);
            return;
        }
        progress(@"Checking yt-dlp", -1);
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            NSFileManager *fm = [NSFileManager defaultManager];
            NSString *problem = [self verifyBinary:tmp versionArg:@"--version" name:@"yt-dlp"];
            if (problem) {
                [fm removeItemAtPath:tmp error:nil];
                if (![self atLeast10_15]) {
                    problem = [problem stringByAppendingString:@"\nCurrent yt-dlp builds need macOS 10.15 or later."];
                }
            } else {
                [fm removeItemAtPath:dst error:nil];
                NSError *mv = nil;
                if (![fm moveItemAtPath:tmp toPath:dst error:&mv]) problem = mv.localizedDescription;
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                if (problem) completion(problem); else doFfmpeg();
            });
        });
    }];
}

@end
