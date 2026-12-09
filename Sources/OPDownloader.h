#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, OPState) {
    OPStateIdle,
    OPStateWorking,
    OPStateDone,
    OPStateFailed
};

@class OPDownloader;

@protocol OPDownloaderDelegate <NSObject>
- (void)downloaderDidChange:(OPDownloader *)downloader;
@end

/// Runs one yt-dlp job and reports progress.
@interface OPDownloader : NSObject

@property (nonatomic, weak) id<OPDownloaderDelegate> delegate;
@property (nonatomic, readonly) OPState state;
@property (nonatomic, readonly, copy) NSString *label;     // what is happening now
@property (nonatomic, readonly) double progress;           // 0...1, or -1 if unknown
@property (nonatomic, readonly, copy) NSString *message;   // file name when done, error text when failed
@property (nonatomic, readonly, copy) NSString *lastFile;  // full path of the result, if known

/// format: mp3 m4a opus flac wav vorbis (audio)  |  mp4 mkv (video)
/// quality: audio -> @"best" or a bitrate such as @"192"; video -> @"best" or a max height such as @"1080"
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
       searchPath:(NSString *)searchPath;

- (void)failWithMessage:(NSString *)message;
- (void)cancel;

@end
