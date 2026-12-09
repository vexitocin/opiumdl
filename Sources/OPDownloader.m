#import "OPDownloader.h"

@interface OPDownloader () {
    NSTask *_task;
    NSMutableData *_buffer;
    BOOL _cancelled;
    BOOL _isVideo;
    NSString *_lastError;
    NSString *_outputPath;
    NSString *_lastDestination;
    NSString *_title;
}
@property (nonatomic, readwrite) OPState state;
@property (nonatomic, readwrite, copy) NSString *label;
@property (nonatomic, readwrite) double progress;
@property (nonatomic, readwrite, copy) NSString *message;
@property (nonatomic, readwrite, copy) NSString *lastFile;
@end

@implementation OPDownloader

- (void)notify {
    [self.delegate downloaderDidChange:self];
}

- (void)failWithMessage:(NSString *)message {
    self.state = OPStateFailed;
    self.message = message;
    [self notify];
}

- (void)startLink:(NSString *)link
           format:(NSString *)format
            video:(BOOL)video
          quality:(NSString *)quality
        embedTags:(BOOL)embed
       customTags:(NSString *)customTags
   outputTemplate:(NSString *)outputTemplate
        outputDir:(NSString *)outputDir
            ytdlp:(NSString *)ytdlp
           ffmpeg:(NSString *)ffmpeg
       searchPath:(NSString *)searchPath {
    if (self.state == OPStateWorking) return;

    _cancelled = NO;
    _isVideo = video;
    _lastError = nil;
    _outputPath = nil;
    _lastDestination = nil;
    _title = nil;
    _buffer = [NSMutableData data];
    self.lastFile = nil;
    self.message = nil;

    NSMutableArray *args = [NSMutableArray arrayWithArray:@[
        @"--yes-playlist", @"--newline", @"--no-colors",
        @"--ffmpeg-location", ffmpeg,
        @"-P", outputDir,
        @"-o", (outputTemplate.length ? outputTemplate : @"%(title)s.%(ext)s")]];

    BOOL canEmbedArt = NO;
    if (video) {
        // Prefer the requested height or lower; for MP4 prefer H.264 + AAC so it plays everywhere.
        NSString *sort = [quality isEqualToString:@"best"] ? @"res" : [@"res:" stringByAppendingString:quality];
        if ([format isEqualToString:@"mp4"]) sort = [sort stringByAppendingString:@",vcodec:h264,acodec:m4a"];
        [args addObjectsFromArray:@[@"-S", sort, @"--merge-output-format", format]];
        canEmbedArt = YES;
    } else {
        [args addObjectsFromArray:@[@"-x", @"--audio-format", format]];
        BOOL lossless = [format isEqualToString:@"flac"] || [format isEqualToString:@"wav"];
        if (!lossless) {
            if (![quality isEqualToString:@"best"]) {
                [args addObjectsFromArray:@[@"--audio-quality", [quality stringByAppendingString:@"K"]]];
            } else if ([format isEqualToString:@"mp3"]) {
                [args addObjectsFromArray:@[@"--audio-quality", @"0"]];
            }
        }
        canEmbedArt = [format isEqualToString:@"mp3"] || [format isEqualToString:@"m4a"];
    }
    if (embed) {
        [args addObject:@"--embed-metadata"];
        if (canEmbedArt) {
            [args addObjectsFromArray:@[@"--embed-thumbnail", @"--convert-thumbnails", @"jpg"]];
        }
    }

    // Custom metadata is passed directly to FFmpeg's metadata writer. Values are
    // shell-quoted because yt-dlp tokenizes the postprocessor argument string.
    NSMutableArray *metadataArgs = [NSMutableArray array];
    for (NSString *entry in [customTags componentsSeparatedByString:@";"]) {
        NSRange equals = [entry rangeOfString:@"="];
        if (equals.location == NSNotFound) continue;
        NSString *key = [[entry substringToIndex:equals.location]
                         stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSString *value = [[entry substringFromIndex:equals.location + 1]
                           stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
                                   @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-."];
        if (key.length == 0 || value.length == 0 ||
            [key rangeOfCharacterFromSet:[allowed invertedSet]].location != NSNotFound) continue;
        NSString *escaped = [value stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"];
        [metadataArgs addObject:[NSString stringWithFormat:@"-metadata %@='%@'", key, escaped]];
    }
    if (metadataArgs.count) {
        NSString *postArgs = [@"ffmpeg:" stringByAppendingString:[metadataArgs componentsJoinedByString:@" "]];
        [args addObjectsFromArray:@[@"--postprocessor-args", postArgs]];
    }

    [args addObject:@"--"];
    [args addObject:link];

    NSMutableDictionary *env = [[[NSProcessInfo processInfo] environment] mutableCopy];
    env[@"PATH"] = searchPath;
    env[@"PYTHONUNBUFFERED"] = @"1";

    NSTask *task = [[NSTask alloc] init];
    [task setLaunchPath:ytdlp];
    [task setArguments:args];
    [task setEnvironment:env];
    [task setStandardInput:[NSFileHandle fileHandleWithNullDevice]];
    NSPipe *pipe = [NSPipe pipe];
    [task setStandardOutput:pipe];
    [task setStandardError:pipe];

    self.state = OPStateWorking;
    self.label = @"Fetching video info…";
    self.progress = -1;
    [self notify];

    @try {
        [task launch];
    } @catch (NSException *e) {
        [self failWithMessage:[@"Couldn't launch yt-dlp: " stringByAppendingString:(e.reason ? e.reason : @"")]];
        return;
    }
    _task = task;

    NSFileHandle *fh = [pipe fileHandleForReading];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        while (YES) {
            NSData *d = [fh availableData];
            if ([d length] == 0) break;
            dispatch_async(dispatch_get_main_queue(), ^{ [self consume:d]; });
        }
        [task waitUntilExit];
        int code = [task terminationStatus];
        dispatch_async(dispatch_get_main_queue(), ^{ [self finishedWithCode:code]; });
    });
}

- (void)cancel {
    _cancelled = YES;
    [_task terminate];
}

#pragma mark - Output parsing

- (void)consume:(NSData *)data {
    [_buffer appendData:data];
    const uint8_t *b = [_buffer bytes];
    NSUInteger len = [_buffer length];
    NSUInteger start = 0;
    for (NSUInteger i = 0; i < len; i++) {
        if (b[i] == '\n' || b[i] == '\r') {
            if (i > start) {
                NSString *s = [[NSString alloc] initWithBytes:(b + start) length:(i - start) encoding:NSUTF8StringEncoding];
                if (s) [self handleLine:s];
            }
            start = i + 1;
        }
    }
    if (start > 0) [_buffer replaceBytesInRange:NSMakeRange(0, start) withBytes:NULL length:0];
}

+ (double)percentInLine:(NSString *)line {
    for (NSString *part in [line componentsSeparatedByString:@" "]) {
        if ([part hasSuffix:@"%"] && part.length > 1) {
            NSScanner *sc = [NSScanner scannerWithString:[part substringToIndex:part.length - 1]];
            double v;
            if ([sc scanDouble:&v] && [sc isAtEnd]) return v;
        }
    }
    return -1;
}

- (void)handleLine:(NSString *)raw {
    NSString *line = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (line.length == 0) return;

    NSString *dl = @"[download] Destination:";
    NSString *ea = @"[ExtractAudio] Destination:";
    NSString *nc = @"[ExtractAudio] Not converting audio ";
    NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];

    if ([line hasPrefix:@"ERROR:"]) {
        _lastError = [[line substringFromIndex:6] stringByTrimmingCharactersInSet:ws];
    } else if ([line hasPrefix:dl]) {
        NSString *path = [[line substringFromIndex:dl.length] stringByTrimmingCharactersInSet:ws];
        _lastDestination = path;
        _title = [[path lastPathComponent] stringByDeletingPathExtension];
        self.label = _title;
        self.progress = -1;
        [self notify];
    } else if ([line hasPrefix:@"[download]"]) {
        double p = [OPDownloader percentInLine:line];
        if (p >= 0) {
            self.label = _title ? _title : @"Downloading…";
            self.progress = p / 100.0;
            [self notify];
        }
    } else if ([line hasPrefix:ea]) {
        _outputPath = [[line substringFromIndex:ea.length] stringByTrimmingCharactersInSet:ws];
        self.label = @"Converting audio…";
        self.progress = -1;
        [self notify];
    } else if ([line hasPrefix:nc]) {
        // e.g. "[ExtractAudio] Not converting audio /path/Title.m4a; file is already in target format m4a"
        NSString *rest = [line substringFromIndex:nc.length];
        NSRange semi = [rest rangeOfString:@"; file is already"];
        if (semi.location != NSNotFound) _outputPath = [rest substringToIndex:semi.location];
    } else if ([line hasPrefix:@"[Merger]"]) {
        NSRange a = [line rangeOfString:@"\""];
        NSRange z = [line rangeOfString:@"\"" options:NSBackwardsSearch];
        if (a.location != NSNotFound && z.location > a.location) {
            _outputPath = [line substringWithRange:NSMakeRange(a.location + 1, z.location - a.location - 1)];
        }
        self.label = @"Merging video & audio…";
        self.progress = -1;
        [self notify];
    } else if ([line hasPrefix:@"[Metadata]"] || [line hasPrefix:@"[EmbedThumbnail]"] || [line hasPrefix:@"[ThumbnailsConvertor]"]) {
        self.label = @"Adding tags & cover art…";
        self.progress = -1;
        [self notify];
    }
}

- (void)finishedWithCode:(int)code {
    if ([_buffer length] > 0) {
        NSString *s = [[NSString alloc] initWithData:_buffer encoding:NSUTF8StringEncoding];
        if (s) [self handleLine:s];
        [_buffer setLength:0];
    }
    _task = nil;

    if (_cancelled) {
        self.state = OPStateIdle;
        self.message = nil;
    } else if (code == 0) {
        NSString *path = _outputPath;
        if (!path && _isVideo) path = _lastDestination;   // single-stream video, no merge step
        if (path) {
            self.lastFile = path;
            self.message = [path lastPathComponent];
        } else {
            self.message = @"your file";
        }
        self.state = OPStateDone;
    } else {
        NSString *reason = _lastError ? _lastError : [NSString stringWithFormat:@"yt-dlp exited with code %d.", code];
        self.message = [reason stringByAppendingString:
            @"\n\nIf this keeps happening, choose “Install / Update Components…” from the menu bar icon to update yt-dlp."];
        self.state = OPStateFailed;
    }
    [self notify];
}

@end
