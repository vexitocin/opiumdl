#import "OPAppDelegate.h"
#import "OPTools.h"
#import <UserNotifications/UserNotifications.h>

static NSString *const kFormat   = @"format";
static NSString *const kAudioQ   = @"audioQuality";
static NSString *const kVideoQ   = @"videoQuality";
static NSString *const kEmbed    = @"embedTags";
static NSString *const kOutDir   = @"outputDir";
static NSString *const kHideDock = @"hideDock";
static NSString *const kFilenameTemplate = @"filenameTemplate";
static NSString *const kDownloadHistory = @"downloadHistory";

static NSColor *OPAccent(void) {
    return [NSColor colorWithCalibratedRed:0.62 green:0.45 blue:0.98 alpha:1.0];
}

static NSTextField *MakeLabel(NSRect frame, NSString *text, NSFont *font, NSColor *color) {
    NSTextField *t = [[NSTextField alloc] initWithFrame:frame];
    [t setStringValue:text];
    [t setBezeled:NO];
    [t setDrawsBackground:NO];
    [t setEditable:NO];
    [t setSelectable:NO];
    if (font)  [t setFont:font];
    if (color) [t setTextColor:color];
    return t;
}

static NSButton *MakeButton(NSRect frame, NSString *title, id target, SEL action) {
    NSButton *b = [[NSButton alloc] initWithFrame:frame];
    [b setTitle:title];
    [b setBezelStyle:NSBezelStyleRounded];
    [b setTarget:target];
    [b setAction:action];
    return b;
}

static NSMenuItem *MakeMenuItem(NSString *title, id target, SEL action, NSString *key) {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:key];
    [item setTarget:target];
    return item;
}

@interface OPLinkTextField : NSTextField
@end

@implementation OPLinkTextField

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) [self registerForDraggedTypes:@[NSPasteboardTypeString, NSPasteboardTypeURL]];
    return self;
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    NSPasteboard *pasteboard = [sender draggingPasteboard];
    return [pasteboard availableTypeFromArray:@[NSPasteboardTypeString, NSPasteboardTypeURL]]
        ? NSDragOperationCopy : NSDragOperationNone;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    NSPasteboard *pasteboard = [sender draggingPasteboard];
    NSString *text = [pasteboard stringForType:NSPasteboardTypeURL];
    if (!text.length) text = [pasteboard stringForType:NSPasteboardTypeString];
    text = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!text.length) return NO;
    [self setStringValue:text];
    return YES;
}

@end

static NSArray *OPVersionComponents(NSString *version) {
    NSString *normalized = [version hasPrefix:@"v"] ? [version substringFromIndex:1] : version;
    NSArray *parts = [normalized componentsSeparatedByString:@"."];
    if (parts.count == 0) return nil;

    NSMutableArray *components = [NSMutableArray arrayWithCapacity:parts.count];
    for (NSString *part in parts) {
        if (part.length == 0) return nil;
        NSScanner *scanner = [NSScanner scannerWithString:part];
        long long value = 0;
        if (![scanner scanLongLong:&value] || ![scanner isAtEnd] || value < 0) return nil;
        [components addObject:@(value)];
    }
    return components;
}

static NSComparisonResult OPCompareVersions(NSArray *left, NSArray *right) {
    NSUInteger count = MAX(left.count, right.count);
    for (NSUInteger i = 0; i < count; i++) {
        long long a = i < left.count ? [left[i] longLongValue] : 0;
        long long b = i < right.count ? [right[i] longLongValue] : 0;
        if (a < b) return NSOrderedAscending;
        if (a > b) return NSOrderedDescending;
    }
    return NSOrderedSame;
}

@implementation OPAppDelegate {
    NSWindow *_window;
    NSTextField *_urlField;
    NSTextField *_statusLabel;
    NSPopUpButton *_formatPopup;
    NSPopUpButton *_qualityPopup;
    NSButton *_embedCheck;
    NSButton *_tagsButton;
    NSWindow *_tagsWindow;
    NSTableView *_tagsTable;
    NSTextField *_tagSearchField;
    NSPopUpButton *_tagPresetPopup;
    NSTextField *_tagSummaryLabel;
    NSMutableArray *_tagRows;
    NSButton *_downloadBtn;
    NSButton *_actionBtn;
    NSButton *_folderBtn;
    NSProgressIndicator *_bar;
    NSTableView *_queueTable;
    NSButton *_retryQueueBtn;
    NSButton *_clearQueueBtn;

    NSStatusItem *_statusItem;
    NSMenu *_menu;
    NSMenu *_qualityMenu;
    NSMenuItem *_statusLine;
    NSMenuItem *_clipItem;
    NSMenuItem *_dockItem;
    NSMenuItem *_updateMenuItem;
    NSArray *_formatMenuItems;
    NSArray *_qualityMenuItems;

    NSArray *_formats;      // array of dictionaries: id, title, video, lossless

    OPDownloader *_dl;
    NSMutableArray *_downloadQueue;
    NSMutableDictionary *_activeQueueItem;
    BOOL _installing;
    NSString *_installMsg;
    double _installFrac;
    NSString *_flash;
    BOOL _updateCheckInProgress;
    NSURLSessionDataTask *_updateCheckTask;
    NSURLSessionDownloadTask *_updateDownloadTask;
}

#pragma mark - Lifecycle

- (void)applicationDidFinishLaunching:(NSNotification *)note {
    [[NSUserDefaults standardUserDefaults] registerDefaults:@{
        kFormat: @"mp3", kAudioQ: @"best", kVideoQ: @"1080", kEmbed: @YES, kHideDock: @NO, kFilenameTemplate: @"%(title)s.%(ext)s"
    }];
    _formats = @[
        @{@"id": @"mp3",    @"title": @"MP3",             @"video": @NO,  @"lossless": @NO},
        @{@"id": @"m4a",    @"title": @"M4A (AAC)",       @"video": @NO,  @"lossless": @NO},
        @{@"id": @"opus",   @"title": @"Opus",            @"video": @NO,  @"lossless": @NO},
        @{@"id": @"vorbis", @"title": @"OGG Vorbis",      @"video": @NO,  @"lossless": @NO},
        @{@"id": @"flac",   @"title": @"FLAC (lossless)", @"video": @NO,  @"lossless": @YES},
        @{@"id": @"wav",    @"title": @"WAV (lossless)",  @"video": @NO,  @"lossless": @YES},
        @{@"id": @"mp4",    @"title": @"Video · MP4",     @"video": @YES, @"lossless": @NO},
        @{@"id": @"mkv",    @"title": @"Video · MKV",     @"video": @YES, @"lossless": @NO},
    ];
    _tagRows = [NSMutableArray array];
    _downloadQueue = [NSMutableArray array];
    NSArray *savedTags = [[self prefs] arrayForKey:@"customTagRows"];
    if (savedTags.count) {
        for (NSDictionary *row in savedTags) {
            if ([row isKindOfClass:[NSDictionary class]])
                [_tagRows addObject:[@{@"key": row[@"key"] ?: @"", @"value": row[@"value"] ?: @""} mutableCopy]];
        }
    } else {
        NSString *legacy = [[self prefs] stringForKey:@"customTags"] ?: @"";
        for (NSString *entry in [legacy componentsSeparatedByString:@";"]) {
            NSRange eq = [entry rangeOfString:@"="];
            if (eq.location != NSNotFound) {
                NSString *key = [[entry substringToIndex:eq.location] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                NSString *value = [[entry substringFromIndex:eq.location + 1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                if (key.length && value.length) [_tagRows addObject:[@{@"key":key, @"value":value} mutableCopy]];
            }
        }
    }
    _dl = [[OPDownloader alloc] init];
    _dl.delegate = self;

    [self buildMainMenu];
    [self buildWindow];
    [self buildStatusItem];
    [self syncSelectors];
    [self applyDockPolicy];

    if (![[NSUserDefaults standardUserDefaults] boolForKey:kHideDock]) [self showWindow];

    [self refreshUI];
    [self ensureComponents:nil];     // first launch: fetch yt-dlp + ffmpeg automatically
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app { return NO; }

- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)flag {
    [self showWindow];
    return YES;
}

- (void)applicationWillTerminate:(NSNotification *)note { [_dl cancel]; }

#pragma mark - Preferences and format helpers

- (NSUserDefaults *)prefs { return [NSUserDefaults standardUserDefaults]; }

- (NSString *)outputDir {
    NSString *s = [[self prefs] stringForKey:kOutDir];
    return (s.length > 0) ? s : [OPTools defaultOutputDir];
}

- (NSInteger)formatIndex {
    NSString *saved = [[self prefs] stringForKey:kFormat];
    for (NSUInteger i = 0; i < _formats.count; i++) {
        if ([_formats[i][@"id"] isEqualToString:saved]) return (NSInteger)i;
    }
    return 0;
}

- (NSDictionary *)currentFormat { return _formats[[self formatIndex]]; }
- (BOOL)isVideo    { return [[self currentFormat][@"video"] boolValue]; }
- (BOOL)isLossless { return [[self currentFormat][@"lossless"] boolValue]; }

- (NSString *)qualityKey { return [self isVideo] ? kVideoQ : kAudioQ; }

- (NSArray *)qualityValues {
    if ([self isLossless]) return @[@"best"];
    if ([self isVideo])    return @[@"best", @"2160", @"1440", @"1080", @"720", @"480", @"360"];
    return @[@"best", @"320", @"256", @"192", @"128"];
}

- (NSArray *)qualityTitles {
    if ([self isLossless]) return @[@"Lossless"];
    if ([self isVideo])    return @[@"Best", @"2160p (4K)", @"1440p", @"1080p", @"720p", @"480p", @"360p"];
    return @[@"Best", @"320 kbps", @"256 kbps", @"192 kbps", @"128 kbps"];
}

- (NSInteger)qualityIndex {
    NSUInteger i = [[self qualityValues] indexOfObject:[[self prefs] stringForKey:[self qualityKey]]];
    return (i == NSNotFound) ? 0 : (NSInteger)i;
}

- (void)setFormatIndex:(NSInteger)i {
    [[self prefs] setObject:_formats[i][@"id"] forKey:kFormat];
    [self syncSelectors];
}

- (void)setQualityIndex:(NSInteger)i {
    if ([self isLossless]) return;
    [[self prefs] setObject:[self qualityValues][i] forKey:[self qualityKey]];
    [self syncSelectors];
}

/// Brings the window popups and the menu bar submenus in line with the saved choices.
- (void)syncSelectors {
    NSInteger fi = [self formatIndex];
    [_formatPopup selectItemAtIndex:fi];
    for (NSMenuItem *m in _formatMenuItems) [m setState:([m tag] == fi) ? 1 : 0];

    BOOL lossless = [self isLossless];
    NSInteger qi = [self qualityIndex];

    [_qualityPopup removeAllItems];
    [_qualityPopup addItemsWithTitles:[self qualityTitles]];
    [_qualityPopup selectItemAtIndex:qi];
    [_qualityPopup setEnabled:(!lossless && ![self isBusy])];

    [_qualityMenu removeAllItems];
    NSMutableArray *items = [NSMutableArray array];
    NSArray *titles = [self qualityTitles];
    for (NSUInteger i = 0; i < titles.count; i++) {
        NSMenuItem *m = [_qualityMenu addItemWithTitle:titles[i]
                                                action:(lossless ? NULL : @selector(menuQuality:))
                                         keyEquivalent:@""];
        if (!lossless) {
            [m setTarget:self];
            [m setTag:(NSInteger)i];
            [m setState:((NSInteger)i == qi) ? 1 : 0];
        }
        [items addObject:m];
    }
    _qualityMenuItems = items;
}

#pragma mark - Main menu

- (void)buildMainMenu {
    NSMenu *bar = [[NSMenu alloc] init];

    NSMenuItem *appItem = MakeMenuItem(@"Opium", nil, NULL, @"");
    [bar addItem:appItem];
    NSMenu *app = [[NSMenu alloc] initWithTitle:@"Opium"];
    [app addItem:MakeMenuItem(@"About Opium", NSApp, @selector(orderFrontStandardAboutPanel:), @"")];
    [app addItem:[NSMenuItem separatorItem]];
    NSMenuItem *services = MakeMenuItem(@"Services", nil, NULL, @"");
    [services setSubmenu:[NSApp servicesMenu]];
    [app addItem:services];
    [app addItem:[NSMenuItem separatorItem]];
    [app addItem:MakeMenuItem(@"Hide Opium", nil, @selector(hide:), @"h")];
    NSMenuItem *hideOthers = MakeMenuItem(@"Hide Others", nil, @selector(hideOtherApplications:), @"h");
    [hideOthers setKeyEquivalentModifierMask:(NSEventModifierFlagCommand | NSEventModifierFlagOption)];
    [app addItem:hideOthers];
    [app addItem:MakeMenuItem(@"Show All", nil, @selector(unhideAllApplications:), @"")];
    [app addItem:[NSMenuItem separatorItem]];
    [app addItem:MakeMenuItem(@"Quit Opium", nil, @selector(terminate:), @"q")];
    [appItem setSubmenu:app];

    NSMenuItem *fileItem = MakeMenuItem(@"File", nil, NULL, @"");
    [bar addItem:fileItem];
    NSMenu *file = [[NSMenu alloc] initWithTitle:@"File"];
    [file addItem:MakeMenuItem(@"New Download", self, @selector(focusURLField:), @"n")];
    [file addItem:MakeMenuItem(@"Download from Clipboard", self, @selector(menuClipboard:), @"")];
    [file addItem:MakeMenuItem(@"Import Links from Text File…", self, @selector(importLinksFromFile:), @"")];
    [file addItem:MakeMenuItem(@"Start Download", self, @selector(downloadClicked:), @"\r")];
    [file addItem:[NSMenuItem separatorItem]];
    [file addItem:MakeMenuItem(@"Choose Download Folder…", self, @selector(chooseFolder:), @"")];
    [file addItem:MakeMenuItem(@"Custom Tags…", self, @selector(showTagsWindow:), @"")];
    [file addItem:MakeMenuItem(@"Download History…", self, @selector(showDownloadHistory:), @"")];
    [file addItem:[NSMenuItem separatorItem]];
    [file addItem:MakeMenuItem(@"Close Window", self, @selector(closeMainWindow:), @"w")];
    [fileItem setSubmenu:file];

    NSMenuItem *editItem = MakeMenuItem(@"Edit", nil, NULL, @"");
    [bar addItem:editItem];
    NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Edit"];
    [edit addItem:MakeMenuItem(@"Undo", nil, @selector(undo:), @"z")];
    [edit addItem:MakeMenuItem(@"Redo", nil, @selector(redo:), @"Z")];
    [edit addItem:[NSMenuItem separatorItem]];
    [edit addItem:MakeMenuItem(@"Cut", nil, @selector(cut:), @"x")];
    [edit addItem:MakeMenuItem(@"Copy", nil, @selector(copy:), @"c")];
    [edit addItem:MakeMenuItem(@"Paste", nil, @selector(paste:), @"v")];
    [edit addItem:MakeMenuItem(@"Select All", nil, @selector(selectAll:), @"a")];
    [editItem setSubmenu:edit];

    NSMenuItem *windowItem = MakeMenuItem(@"Window", nil, NULL, @"");
    [bar addItem:windowItem];
    NSMenu *windowMenu = [[NSMenu alloc] initWithTitle:@"Window"];
    [windowMenu addItem:MakeMenuItem(@"Show Main Window", self, @selector(menuShowWindow:), @"")];
    [windowMenu addItem:[NSMenuItem separatorItem]];
    [windowMenu addItem:MakeMenuItem(@"Minimize", nil, @selector(performMiniaturize:), @"m")];
    [windowMenu addItem:MakeMenuItem(@"Zoom", nil, @selector(performZoom:), @"")];
    [windowMenu addItem:[NSMenuItem separatorItem]];
    [windowMenu addItem:MakeMenuItem(@"Bring All to Front", nil, @selector(arrangeInFront:), @"")];
    [windowItem setSubmenu:windowMenu];
    [NSApp setWindowsMenu:windowMenu];

    NSMenuItem *helpItem = MakeMenuItem(@"Help", nil, NULL, @"");
    [bar addItem:helpItem];
    NSMenu *help = [[NSMenu alloc] initWithTitle:@"Help"];
    NSMenuItem *githubItem = MakeMenuItem(@"Opium on GitHub", self, @selector(openSupportedSite:), @"");
    [githubItem setRepresentedObject:[NSURL URLWithString:@"https://github.com/vexitocin/opiumdl"]];
    [help addItem:githubItem];
    [help addItem:[NSMenuItem separatorItem]];

    NSMenu *sites = [[NSMenu alloc] initWithTitle:@"Popular Supported Sites"];
    NSArray *popularSites = @[
        @{@"name": @"YouTube", @"url": @"https://www.youtube.com/"},
        @{@"name": @"SoundCloud", @"url": @"https://soundcloud.com/"},
        @{@"name": @"TikTok", @"url": @"https://www.tiktok.com/"},
        @{@"name": @"Instagram", @"url": @"https://www.instagram.com/"},
        @{@"name": @"Facebook", @"url": @"https://www.facebook.com/"},
        @{@"name": @"X (Twitter)", @"url": @"https://x.com/"},
        @{@"name": @"Reddit", @"url": @"https://www.reddit.com/"},
        @{@"name": @"Vimeo", @"url": @"https://vimeo.com/"},
        @{@"name": @"Twitch", @"url": @"https://www.twitch.tv/"},
        @{@"name": @"Dailymotion", @"url": @"https://www.dailymotion.com/"},
        @{@"name": @"Bandcamp", @"url": @"https://bandcamp.com/"},
        @{@"name": @"Bilibili", @"url": @"https://www.bilibili.com/"},
    ];
    for (NSDictionary *site in popularSites) {
        NSMenuItem *siteItem = MakeMenuItem(site[@"name"], self, @selector(openSupportedSite:), @"");
        [siteItem setRepresentedObject:[NSURL URLWithString:site[@"url"]]];
        [sites addItem:siteItem];
    }
    NSMenuItem *sitesItem = MakeMenuItem(@"Popular Supported Sites", nil, NULL, @"");
    [sitesItem setSubmenu:sites];
    [help addItem:sitesItem];
    NSMenuItem *fullList = MakeMenuItem(@"Full yt-dlp Supported Sites List…", self, @selector(openSupportedSite:), @"");
    [fullList setRepresentedObject:[NSURL URLWithString:@"https://github.com/yt-dlp/yt-dlp/blob/master/supportedsites.md"]];
    [help addItem:fullList];
    [helpItem setSubmenu:help];
    [NSApp setHelpMenu:help];

    [NSApp setMainMenu:bar];
}

#pragma mark - Window

- (void)buildWindow {
    NSUInteger style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable;
    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 860, 420)
                                          styleMask:style
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
    [_window setTitle:@"Opium"];
    [_window setReleasedWhenClosed:NO];
    [_window center];
    NSView *v = [_window contentView];

    NSString *logoPath = [[NSBundle mainBundle] pathForResource:@"opiumdl" ofType:@"png"];
    NSImage *logo = logoPath ? [[NSImage alloc] initWithContentsOfFile:logoPath] : nil;
    if (logo) {
        NSImageView *logoView = [[NSImageView alloc] initWithFrame:NSMakeRect(20, 338, 210, 75)];
        [logoView setImage:logo];
        [logoView setImageScaling:NSImageScaleProportionallyUpOrDown];
        [v addSubview:logoView];
    } else {
        [v addSubview:MakeLabel(NSMakeRect(20, 357, 210, 36), @"Opium",
                                [NSFont boldSystemFontOfSize:28], OPAccent())];
    }
    [v addSubview:MakeLabel(NSMakeRect(250, 374, 290, 20), @"YouTube, SoundCloud & more",
                            [NSFont systemFontOfSize:13], [NSColor secondaryLabelColor])];
    [v addSubview:MakeLabel(NSMakeRect(250, 350, 290, 18), @"Audio, video and playlists in one place",
                            [NSFont systemFontOfSize:11], [NSColor tertiaryLabelColor])];

    NSBox *divider = [[NSBox alloc] initWithFrame:NSMakeRect(560, 20, 1, 380)];
    [divider setBoxType:NSBoxSeparator];
    [v addSubview:divider];

    _urlField = [[OPLinkTextField alloc] initWithFrame:NSMakeRect(20, 286, 360, 24)];
    [_urlField setPlaceholderString:@"Paste or drop a supported media link…"];
    [_urlField setTarget:self];
    [_urlField setAction:@selector(downloadClicked:)];
    [v addSubview:_urlField];
    [v addSubview:MakeButton(NSMakeRect(390, 284, 68, 28), @"Paste", self, @selector(pasteClicked:))];
    _downloadBtn = MakeButton(NSMakeRect(466, 282, 94, 32), @"Download", self, @selector(downloadClicked:));
    [_downloadBtn setKeyEquivalent:@"\r"];
    [v addSubview:_downloadBtn];

    [v addSubview:MakeLabel(NSMakeRect(20, 250, 50, 17), @"Format:", [NSFont systemFontOfSize:13], nil)];
    _formatPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(72, 245, 180, 26) pullsDown:NO];
    for (NSDictionary *f in _formats) [_formatPopup addItemWithTitle:f[@"title"]];
    [_formatPopup setTarget:self];
    [_formatPopup setAction:@selector(formatChanged:)];
    [v addSubview:_formatPopup];

    [v addSubview:MakeLabel(NSMakeRect(274, 250, 56, 17), @"Quality:", [NSFont systemFontOfSize:13], nil)];
    _qualityPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(332, 245, 160, 26) pullsDown:NO];
    [_qualityPopup setTarget:self];
    [_qualityPopup setAction:@selector(qualityChanged:)];
    [v addSubview:_qualityPopup];

    _embedCheck = [[NSButton alloc] initWithFrame:NSMakeRect(20, 205, 220, 22)];
    [_embedCheck setButtonType:NSButtonTypeSwitch];
    [_embedCheck setTitle:@"Cover art & tags"];
    [_embedCheck setState:[[self prefs] boolForKey:kEmbed] ? 1 : 0];
    [_embedCheck setTarget:self];
    [_embedCheck setAction:@selector(embedToggled:)];
    [v addSubview:_embedCheck];

    _tagsButton = MakeButton(NSMakeRect(20, 158, 160, 28), @"Custom Tags…", self, @selector(showTagsWindow:));
    [v addSubview:_tagsButton];
    [v addSubview:MakeLabel(NSMakeRect(190, 163, 330, 18), @"Add or edit audio metadata before saving",
                            [NSFont systemFontOfSize:11], [NSColor secondaryLabelColor])];

    _bar = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(20, 125, 540, 12)];
    [_bar setMinValue:0];
    [_bar setMaxValue:100];
    [_bar setIndeterminate:YES];
    [_bar setHidden:YES];
    [v addSubview:_bar];

    _statusLabel = MakeLabel(NSMakeRect(20, 73, 540, 42), @"", [NSFont systemFontOfSize:12], nil);
    [[_statusLabel cell] setWraps:YES];
    [[_statusLabel cell] setLineBreakMode:NSLineBreakByWordWrapping];
    [v addSubview:_statusLabel];

    _folderBtn = MakeButton(NSMakeRect(20, 20, 280, 28), @"", self, @selector(chooseFolder:));
    [v addSubview:_folderBtn];
    [self updateFolderButton];

    _actionBtn = MakeButton(NSMakeRect(440, 20, 120, 28), @"", self, @selector(actionClicked:));
    [_actionBtn setHidden:YES];
    [v addSubview:_actionBtn];

    [v addSubview:MakeLabel(NSMakeRect(580, 378, 260, 20), @"Download Queue",
                            [NSFont boldSystemFontOfSize:13], OPAccent())];

    NSScrollView *queueScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(580, 70, 260, 292)];
    [queueScroll setHasVerticalScroller:YES];
    [queueScroll setBorderType:NSBezelBorder];
    _queueTable = [[NSTableView alloc] initWithFrame:[[queueScroll contentView] bounds]];
    [_queueTable setDataSource:self];
    [_queueTable setDelegate:self];
    [_queueTable setUsesAlternatingRowBackgroundColors:YES];
    [_queueTable setColumnAutoresizingStyle:NSTableViewUniformColumnAutoresizingStyle];

    NSTableColumn *linkColumn = [[NSTableColumn alloc] initWithIdentifier:@"link"];
    [[linkColumn headerCell] setStringValue:@"Link"];
    [linkColumn setWidth:170];
    [_queueTable addTableColumn:linkColumn];

    NSTableColumn *statusColumn = [[NSTableColumn alloc] initWithIdentifier:@"status"];
    [[statusColumn headerCell] setStringValue:@"Status"];
    [statusColumn setWidth:82];
    [_queueTable addTableColumn:statusColumn];

    [queueScroll setDocumentView:_queueTable];
    [v addSubview:queueScroll];

    _retryQueueBtn = MakeButton(NSMakeRect(580, 20, 64, 28), @"Retry",
                                self, @selector(retryQueuedItem:));
    [v addSubview:_retryQueueBtn];

    _clearQueueBtn = MakeButton(NSMakeRect(648, 20, 106, 28), @"Clear Finished",
                                self, @selector(clearQueue:));
    [v addSubview:_clearQueueBtn];

    NSButton *removeBtn = MakeButton(NSMakeRect(760, 20, 80, 28), @"Remove",
                                     self, @selector(removeQueuedItem:));
    [v addSubview:removeBtn];
}

- (void)updateFolderButton {
    [_folderBtn setTitle:[NSString stringWithFormat:@"Save to: %@…", [[self outputDir] lastPathComponent]]];
}

- (void)showWindow {
    [NSApp activateIgnoringOtherApps:YES];
    [_window makeKeyAndOrderFront:nil];
}

- (void)focusURLField:(id)sender {
    [self showWindow];
    [_window makeFirstResponder:_urlField];
}

- (void)closeMainWindow:(id)sender {
    [_window performClose:sender];
}

- (void)openSupportedSite:(NSMenuItem *)sender {
    NSURL *url = [sender representedObject];
    if (!url || [[NSWorkspace sharedWorkspace] openURL:url]) return;

    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Couldn't open the link";
    alert.informativeText = @"macOS couldn't open this website in your default browser.";
    [alert addButtonWithTitle:@"OK"];
    [alert runModal];
}

#pragma mark - Menu bar item

- (NSImage *)menuBarIcon {
    // Custom poppy glyph shipped in Resources/MenuIcon.png (black + alpha, drawn as a template).
    NSString *path = [[NSBundle mainBundle] pathForResource:@"MenuIcon" ofType:@"png"];
    NSImage *custom = path ? [[NSImage alloc] initWithContentsOfFile:path] : nil;
    if (custom) {
        [custom setSize:NSMakeSize(18, 18)];     // source is 72px, so it stays sharp on Retina
        [custom setTemplate:YES];
        return custom;
    }
    return [self fallbackMenuBarIcon];
}

- (NSImage *)fallbackMenuBarIcon {
    NSImage *img = [NSImage imageWithSize:NSMakeSize(18, 18) flipped:NO drawingHandler:^BOOL(NSRect r) {
        [[NSColor blackColor] set];
        NSBezierPath *ring = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(2, 2, 14, 14)];
        [ring setLineWidth:1.5];
        [ring stroke];

        NSBezierPath *arrow = [NSBezierPath bezierPath];
        [arrow setLineWidth:1.6];
        [arrow setLineCapStyle:NSLineCapStyleRound];
        [arrow setLineJoinStyle:NSLineJoinStyleRound];
        [arrow moveToPoint:NSMakePoint(9, 12.5)];
        [arrow lineToPoint:NSMakePoint(9, 5.5)];
        [arrow moveToPoint:NSMakePoint(5.8, 8.6)];
        [arrow lineToPoint:NSMakePoint(9, 5.4)];
        [arrow lineToPoint:NSMakePoint(12.2, 8.6)];
        [arrow stroke];
        return YES;
    }];
    [img setTemplate:YES];
    return img;
}

- (NSMenuItem *)addMenuItem:(NSString *)title action:(SEL)action {
    NSMenuItem *item = [_menu addItemWithTitle:title action:action keyEquivalent:@""];
    [item setTarget:self];
    return item;
}

- (void)buildStatusItem {
    _statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
    NSImage *icon = [self menuBarIcon];
    if ([_statusItem respondsToSelector:@selector(button)]) {
        NSStatusBarButton *b = [_statusItem button];
        [b setImage:icon];
        [b setImagePosition:NSImageLeft];
        [b setToolTip:@"Opium"];
    } else {
        [_statusItem setImage:icon];
        [_statusItem setHighlightMode:YES];
        [_statusItem setToolTip:@"Opium"];
    }

    _menu = [[NSMenu alloc] initWithTitle:@"Opium"];
    _statusLine = [_menu addItemWithTitle:@"Opium — idle" action:NULL keyEquivalent:@""];
    [_menu addItem:[NSMenuItem separatorItem]];

    _clipItem = [self addMenuItem:@"Download Link from Clipboard" action:@selector(menuClipboard:)];
    [self addMenuItem:@"Open Opium Window" action:@selector(menuShowWindow:)];
    [_menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *fItem = [[NSMenuItem alloc] initWithTitle:@"Format" action:NULL keyEquivalent:@""];
    NSMenu *fMenu = [[NSMenu alloc] initWithTitle:@"Format"];
    NSMutableArray *fItems = [NSMutableArray array];
    for (NSUInteger i = 0; i < _formats.count; i++) {
        NSMenuItem *m = [fMenu addItemWithTitle:_formats[i][@"title"] action:@selector(menuFormat:) keyEquivalent:@""];
        [m setTarget:self];
        [m setTag:(NSInteger)i];
        [fItems addObject:m];
    }
    _formatMenuItems = fItems;
    [fItem setSubmenu:fMenu];
    [_menu addItem:fItem];

    NSMenuItem *qItem = [[NSMenuItem alloc] initWithTitle:@"Quality" action:NULL keyEquivalent:@""];
    _qualityMenu = [[NSMenu alloc] initWithTitle:@"Quality"];
    [qItem setSubmenu:_qualityMenu];
    [_menu addItem:qItem];

    [_menu addItem:[NSMenuItem separatorItem]];
    [self addMenuItem:@"Open Downloads Folder" action:@selector(menuOpenFolder:)];
    [self addMenuItem:@"Download History…" action:@selector(showDownloadHistory:)];
    [self addMenuItem:@"Play Latest Download" action:@selector(playLatestDownload:)];
    [self addMenuItem:@"Filename Template…" action:@selector(showFilenameTemplateSettings:)];
    [self addMenuItem:@"Install / Update Components…" action:@selector(menuInstall:)];
    _updateMenuItem = [self addMenuItem:@"Check for Opium Updates…" action:@selector(checkForUpdates:)];
    _dockItem = [self addMenuItem:@"Show Opium in Dock" action:@selector(menuToggleDock:)];
    [_menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *quit = [_menu addItemWithTitle:@"Quit Opium" action:@selector(terminate:) keyEquivalent:@""];
    [quit setTarget:NSApp];

    [_statusItem setMenu:_menu];
}

- (void)setBarTitle:(NSString *)t {
    NSString *s = t ? t : @"";
    if ([_statusItem respondsToSelector:@selector(button)]) [[_statusItem button] setTitle:s];
    else [_statusItem setTitle:s];
}

- (void)applyDockPolicy {
    BOOL hide = [[self prefs] boolForKey:kHideDock];
    [NSApp setActivationPolicy:hide ? NSApplicationActivationPolicyAccessory : NSApplicationActivationPolicyRegular];
    [_dockItem setState:hide ? 0 : 1];
}

#pragma mark - UI state

- (BOOL)isBusy { return _installing || _dl.state == OPStateWorking; }

- (BOOL)canRetrySelectedQueueItem {
    NSInteger row = [_queueTable selectedRow];
    if (row < 0 || (NSUInteger)row >= _downloadQueue.count) return NO;
    NSString *status = _downloadQueue[(NSUInteger)row][@"status"];
    return [status isEqualToString:@"Failed"] || [status isEqualToString:@"Cancelled"];
}

- (void)refreshUI {
    BOOL working = (_dl.state == OPStateWorking);
    BOOL busy = [self isBusy];

    NSString *text = @"Paste a link and press Download.";
    NSString *menuLine = @"Opium — idle";
    NSString *barTitle = @"";
    NSString *actionTitle = nil;
    double prog = -1;
    BOOL showBar = NO;

    if (_installing) {
        text = (_installFrac >= 0)
            ? [NSString stringWithFormat:@"%@… %d%%", _installMsg, (int)(_installFrac * 100)]
            : [_installMsg stringByAppendingString:@"…"];
        prog = _installFrac;
        showBar = YES;
        menuLine = [@"Opium — " stringByAppendingString:text];
        barTitle = @"…";
    } else if (working) {
        prog = _dl.progress;
        showBar = YES;
        text = (prog >= 0)
            ? [NSString stringWithFormat:@"%@ — %d%%", _dl.label, (int)(prog * 100)]
            : _dl.label;
        menuLine = [@"Opium — " stringByAppendingString:text];
        barTitle = (prog >= 0) ? [NSString stringWithFormat:@"%d%%", (int)(prog * 100)] : @"…";
        actionTitle = @"Cancel";
    } else if (_dl.state == OPStateDone) {
        NSString *name = _dl.message ? _dl.message : @"";
        text = [@"✓ Saved " stringByAppendingString:name];
        menuLine = text;
        actionTitle = @"Show in Finder";
    } else if (_dl.state == OPStateFailed) {
        NSString *msg = _dl.message ? _dl.message : @"Something went wrong.";
        text = [@"⚠ " stringByAppendingString:msg];
        menuLine = @"Opium — last download failed";
    }
    if (!busy && _flash) barTitle = _flash;

    if (menuLine.length > 60) menuLine = [[menuLine substringToIndex:57] stringByAppendingString:@"…"];

    [_statusLabel setStringValue:text];
    [_statusLine setTitle:menuLine];
    [self setBarTitle:barTitle];

    [_bar setHidden:!showBar];
    if (showBar && prog >= 0) {
        [_bar stopAnimation:nil];
        [_bar setIndeterminate:NO];
        [_bar setDoubleValue:prog * 100.0];
    } else if (showBar) {
        [_bar setIndeterminate:YES];
        [_bar startAnimation:nil];
    } else {
        [_bar stopAnimation:nil];
    }

    [_downloadBtn setEnabled:!_installing];
    [_downloadBtn setTitle:busy ? @"Add to Queue" : @"Download"];
    [_retryQueueBtn setEnabled:([self canRetrySelectedQueueItem] && !_installing)];
    [_clearQueueBtn setEnabled:_downloadQueue.count > 0];
    [_folderBtn setEnabled:!busy];
    [_formatPopup setEnabled:!busy];
    [_qualityPopup setEnabled:(!busy && ![self isLossless])];
    [_tagsButton setEnabled:!busy];
    if (actionTitle) { [_actionBtn setTitle:actionTitle]; [_actionBtn setHidden:NO]; }
    else             { [_actionBtn setHidden:YES]; }
}

- (void)flash:(NSString *)s {
    _flash = s;
    NSString *mine = s;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if ([self->_flash isEqualToString:mine]) {
            self->_flash = nil;
            [self refreshUI];
        }
    });
}

- (void)downloaderDidChange:(OPDownloader *)d {
    if (d.state == OPStateDone) {
        NSDictionary *completedItem = [_activeQueueItem copy] ?: @{};
        if (_activeQueueItem) _activeQueueItem[@"status"] = @"Done";
        _activeQueueItem = nil;
        [self flash:@"✓"];
        NSMutableArray *history = [[[self prefs] arrayForKey:kDownloadHistory] mutableCopy] ?: [NSMutableArray array];
        [history insertObject:@{@"url": completedItem[@"link"] ?: @"", @"name": d.message ?: @"Download", @"path": d.lastFile ?: @"", @"date": @([[NSDate date] timeIntervalSince1970]), @"format": completedItem[@"format"] ?: @""} atIndex:0];
        if (history.count > 500) [history removeObjectsInRange:NSMakeRange(500, history.count - 500)];
        [[self prefs] setObject:history forKey:kDownloadHistory];
        [self postDownloadNotificationTitle:@"Download complete" body:[NSString stringWithFormat:@"Saved %@", d.message ?: @"your file"]];
    } else if (d.state == OPStateFailed) {
        if (_activeQueueItem) _activeQueueItem[@"status"] = @"Failed";
        _activeQueueItem = nil;
        [self flash:@"!"];
        NSAlert *alert = [[NSAlert alloc] init];
        [alert setAlertStyle:NSAlertStyleCritical];
        [alert setMessageText:@"Download failed"];
        [alert setInformativeText:d.message ?: @"An unknown error occurred."];
        [alert addButtonWithTitle:@"OK"];
        [alert runModal];
    } else if (d.state == OPStateIdle) {
        if (_activeQueueItem) {
            _activeQueueItem[@"status"] = @"Cancelled";
            _activeQueueItem = nil;
        }
    }
    [_queueTable reloadData];
    [self refreshUI];
    [self startNextQueuedJob];
}

#pragma mark - Components

- (void)ensureComponents:(void (^)(void))then {
    if ([OPTools findYtDlp] && [OPTools findFfmpeg]) {
        if (then) then();
        return;
    }
    if (_installing) return;
    _installing = YES;
    _installMsg = @"Setting up";
    _installFrac = -1;
    [self refreshUI];
    [self runInstallForce:NO then:then];
}

- (void)runInstallForce:(BOOL)force then:(void (^)(void))then {
    [OPTools installForce:force
                 progress:^(NSString *label, double f) {
                     self->_installMsg = label;
                     self->_installFrac = f;
                     [self refreshUI];
                 }
               completion:^(NSString *err) {
                     self->_installing = NO;
                     if (err) {
                         [self->_dl failWithMessage:err];
                     } else {
                         [self refreshUI];
                         if (then) then();
                     }
                 }];
}

#pragma mark - Downloading

- (void)beginDownload:(NSString *)raw {
    NSArray *parts = [raw componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    BOOL added = NO;
    for (NSString *part in parts) {
        NSString *link = [part stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!link.length) continue;
        NSString *scheme = [[[NSURL URLWithString:link] scheme] lowercaseString];
        BOOL ok = [scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"];
        if (!ok) {
            if (_activeQueueItem || _dl.state == OPStateWorking) {
                NSAlert *alert = [[NSAlert alloc] init];
                [alert setAlertStyle:NSAlertStyleWarning];
                [alert setMessageText:@"Invalid download link"];
                [alert setInformativeText:@"Copy or paste a full link starting with http:// or https://"];
                [alert addButtonWithTitle:@"OK"];
                [alert runModal];
            } else {
                [_dl failWithMessage:@"Copy or paste a full link starting with http:// or https://"];
            }
            continue;
        }
        NSArray *history = [[self prefs] arrayForKey:kDownloadHistory] ?: @[];
        BOOL duplicate = NO;
        for (NSDictionary *entry in history) {
            if ([entry[@"url"] isEqualToString:link]) { duplicate = YES; break; }
        }
        if (duplicate) {
            NSAlert *alert = [[NSAlert alloc] init];
            alert.alertStyle = NSAlertStyleWarning;
            alert.messageText = @"Already downloaded";
            alert.informativeText = @"This exact link appears in Opium's download history. Add it again anyway?";
            [alert addButtonWithTitle:@"Download Again"];
            [alert addButtonWithTitle:@"Skip"];
            if ([alert runModal] != NSAlertFirstButtonReturn) continue;
        }
        [self enqueueLink:link];
        added = YES;
    }
    if (added) {
        [_urlField setStringValue:@""];
        [_queueTable reloadData];
        [self refreshUI];
        [self startNextQueuedJob];
    }
}

- (void)enqueueLink:(NSString *)link {
    [self saveTagRows];
    NSMutableDictionary *item = [NSMutableDictionary dictionaryWithDictionary:@{
        @"link": link,
        @"status": @"Queued",
        @"format": [self currentFormat][@"id"],
        @"video": @([self isVideo]),
        @"quality": [self qualityValues][[self qualityIndex]],
        @"embedTags": @([[self prefs] boolForKey:kEmbed]),
        @"customTags": [self serializedCustomTags],
        @"outputDir": [self outputDir]
    }];
    [_downloadQueue addObject:item];
}

- (void)startNow:(NSString *)link
          format:(NSString *)format
           video:(BOOL)video
         quality:(NSString *)quality
       embedTags:(BOOL)embedTags
      customTags:(NSString *)customTags
       outputDir:(NSString *)outputDir {
    [_dl startLink:link
            format:format
             video:video
           quality:quality
         embedTags:embedTags
        customTags:customTags
    outputTemplate:([[self prefs] stringForKey:kFilenameTemplate] ?: @"%(title)s.%(ext)s")
         outputDir:outputDir
             ytdlp:[OPTools findYtDlp]
            ffmpeg:[OPTools findFfmpeg]
        searchPath:[OPTools searchPath]];
}

- (void)startNextQueuedJob {
    if (_installing || _activeQueueItem || _dl.state == OPStateWorking) return;

    NSMutableDictionary *next = nil;
    for (NSMutableDictionary *item in _downloadQueue) {
        if ([item[@"status"] isEqualToString:@"Queued"]) {
            next = item;
            break;
        }
    }
    if (!next) return;

    next[@"status"] = @"Downloading";
    _activeQueueItem = next;
    [_queueTable reloadData];
    [self refreshUI];
    [self ensureComponents:^{
        [self startNow:next[@"link"]
                format:next[@"format"]
                 video:[next[@"video"] boolValue]
               quality:next[@"quality"]
             embedTags:[next[@"embedTags"] boolValue]
            customTags:next[@"customTags"]
             outputDir:next[@"outputDir"]];
    }];
}

#pragma mark - Window actions

- (void)pasteClicked:(id)sender {
    NSString *s = [[NSPasteboard generalPasteboard] stringForType:NSPasteboardTypeString];
    if (s) [_urlField setStringValue:[s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]];
}

- (void)importLinksFromFile:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    [panel setCanChooseFiles:YES];
    [panel setCanChooseDirectories:NO];
    [panel setAllowsMultipleSelection:NO];
    [panel setPrompt:@"Import"];
    [NSApp activateIgnoringOtherApps:YES];
    if ([panel runModal] != NSModalResponseOK) return;
    NSURL *url = [panel URL];
    if (!url) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.alertStyle = NSAlertStyleCritical;
        alert.messageText = @"No file was selected";
        alert.informativeText = @"Choose a text file containing one link per line.";
        [alert addButtonWithTitle:@"OK"];
        [alert runModal];
        return;
    }

    NSError *error = nil;
    NSString *contents = [NSString stringWithContentsOfURL:url
                                                  encoding:NSUTF8StringEncoding
                                                     error:&error];
    if (!contents) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.alertStyle = NSAlertStyleCritical;
        alert.messageText = @"Couldn't read the link file";
        alert.informativeText = error.localizedDescription ?: @"The file isn't readable text.";
        [alert addButtonWithTitle:@"OK"];
        [alert runModal];
        return;
    }
    if (![[contents stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length]) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.alertStyle = NSAlertStyleWarning;
        alert.messageText = @"No links found";
        alert.informativeText = @"The selected text file is empty.";
        [alert addButtonWithTitle:@"OK"];
        [alert runModal];
        return;
    }

    NSString *pendingLink = [_urlField stringValue];
    [self beginDownload:contents];
    if (pendingLink.length) [_urlField setStringValue:pendingLink];
}

- (void)downloadClicked:(id)sender { [self beginDownload:[_urlField stringValue]]; }

- (void)formatChanged:(id)sender  { [self setFormatIndex:[_formatPopup indexOfSelectedItem]]; }

- (void)qualityChanged:(id)sender { [self setQualityIndex:[_qualityPopup indexOfSelectedItem]]; }

- (void)embedToggled:(id)sender { [[self prefs] setBool:([_embedCheck state] != 0) forKey:kEmbed]; }


#pragma mark - Custom tag editor

- (NSString *)serializedCustomTags {
    NSMutableArray *parts = [NSMutableArray array];
    for (NSDictionary *row in _tagRows) {
        NSString *key = [row[@"key"] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSString *value = [row[@"value"] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (key.length && value.length) [parts addObject:[NSString stringWithFormat:@"%@=%@", key, value]];
    }
    return [parts componentsJoinedByString:@";"];
}

- (void)saveTagRows {
    [[self prefs] setObject:_tagRows forKey:@"customTagRows"];
    [[self prefs] setObject:[self serializedCustomTags] forKey:@"customTags"];
}

- (void)showTagsWindow:(id)sender {
    if (_tagsWindow) {
        [NSApp activateIgnoringOtherApps:YES];
        [_tagsWindow makeKeyAndOrderFront:nil];
        return;
    }

    _tagsWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 480)
                                               styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable)
                                                 backing:NSBackingStoreBuffered defer:NO];
    [_tagsWindow setTitle:@"Custom Tags"];
    [_tagsWindow setReleasedWhenClosed:NO];
    [_tagsWindow setDelegate:self];
    [_tagsWindow center];
    NSView *content = [_tagsWindow contentView];

    [content addSubview:MakeLabel(NSMakeRect(24, 438, 652, 26),
        @"Audio Metadata", [NSFont boldSystemFontOfSize:18], OPAccent())];
    [content addSubview:MakeLabel(NSMakeRect(24, 414, 652, 18),
        @"Metadata fields embedded in compatible audio downloads.",
        [NSFont systemFontOfSize:12], [NSColor secondaryLabelColor])];

    NSBox *tagDivider = [[NSBox alloc] initWithFrame:NSMakeRect(24, 406, 652, 1)];
    [tagDivider setBoxType:NSBoxSeparator];
    [content addSubview:tagDivider];

    [content addSubview:MakeLabel(NSMakeRect(24, 380, 48, 20),
        @"Preset:", [NSFont systemFontOfSize:12], nil)];
    _tagPresetPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(76, 375, 210, 26) pullsDown:NO];
    [_tagPresetPopup addItemsWithTitles:@[@"Choose a preset…", @"Music", @"Album", @"Video", @"Podcast"]];
    [_tagPresetPopup setTarget:self];
    [_tagPresetPopup setAction:@selector(tagPresetChanged:)];
    [content addSubview:_tagPresetPopup];

    [content addSubview:MakeLabel(NSMakeRect(316, 380, 48, 20),
        @"Search:", [NSFont systemFontOfSize:12], nil)];
    _tagSearchField = [[NSTextField alloc] initWithFrame:NSMakeRect(368, 376, 308, 24)];
    [_tagSearchField setPlaceholderString:@"Find a tag"];
    [_tagSearchField setTarget:self];
    [_tagSearchField setAction:@selector(searchTags:)];
    [content addSubview:_tagSearchField];

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(24, 104, 652, 258)];
    [scroll setHasVerticalScroller:YES];
    [scroll setBorderType:NSBezelBorder];
    _tagsTable = [[NSTableView alloc] initWithFrame:[[scroll contentView] bounds]];
    [_tagsTable setDataSource:self];
    [_tagsTable setDelegate:self];
    [_tagsTable setUsesAlternatingRowBackgroundColors:YES];
    [_tagsTable setRowHeight:24];
    [_tagsTable setGridStyleMask:NSTableViewSolidHorizontalGridLineMask];

    NSTableColumn *keyCol = [[NSTableColumn alloc] initWithIdentifier:@"key"];
    [[keyCol headerCell] setStringValue:@"Tag"];
    [keyCol setWidth:170];
    [keyCol setEditable:YES];
    [_tagsTable addTableColumn:keyCol];

    NSTableColumn *valueCol = [[NSTableColumn alloc] initWithIdentifier:@"value"];
    [[valueCol headerCell] setStringValue:@"Value"];
    [valueCol setWidth:455];
    [valueCol setEditable:YES];
    [_tagsTable addTableColumn:valueCol];

    [scroll setDocumentView:_tagsTable];
    [content addSubview:scroll];

    _tagSummaryLabel = MakeLabel(NSMakeRect(24, 76, 652, 18), @"",
                                 [NSFont systemFontOfSize:11], [NSColor secondaryLabelColor]);
    [content addSubview:_tagSummaryLabel];

    [content addSubview:MakeButton(NSMakeRect(24, 24, 72, 28), @"Add", self, @selector(addTagRow:))];
    [content addSubview:MakeButton(NSMakeRect(104, 24, 92, 28), @"Duplicate", self, @selector(duplicateTagRow:))];
    [content addSubview:MakeButton(NSMakeRect(204, 24, 76, 28), @"Remove", self, @selector(removeTagRow:))];
    [content addSubview:MakeButton(NSMakeRect(360, 24, 78, 28), @"Move Up", self, @selector(moveTagUp:))];
    [content addSubview:MakeButton(NSMakeRect(446, 24, 94, 28), @"Move Down", self, @selector(moveTagDown:))];
    [content addSubview:MakeButton(NSMakeRect(548, 24, 64, 28), @"Clean", self, @selector(cleanTagRows:))];
    [content addSubview:MakeButton(NSMakeRect(620, 24, 56, 28), @"Done", self, @selector(closeTagsWindow:))];

    [NSApp activateIgnoringOtherApps:YES];
    [_tagsWindow makeKeyAndOrderFront:nil];
    if (_tagRows.count == 0) {
        [_tagRows addObjectsFromArray:@[
            [@{@"key":@"artist", @"value":@""} mutableCopy],
            [@{@"key":@"album", @"value":@""} mutableCopy],
            [@{@"key":@"genre", @"value":@""} mutableCopy],
            [@{@"key":@"date", @"value":@""} mutableCopy]
        ]];
    }
    [self updateTagSummary];
    [_tagsTable reloadData];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    if (tableView == _queueTable) return (NSInteger)_downloadQueue.count;
    return (NSInteger)_tagRows.count;
}

- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    if (tableView == _queueTable) {
        NSDictionary *item = _downloadQueue[(NSUInteger)row];
        if ([[column identifier] isEqualToString:@"link"]) {
            NSString *link = item[@"link"] ?: @"";
            NSURL *url = [NSURL URLWithString:link];
            return url.lastPathComponent.length ? url.lastPathComponent : link;
        }
        return item[@"status"] ?: @"";
    }
    return _tagRows[(NSUInteger)row][[column identifier]] ?: @"";
}

- (void)tableView:(NSTableView *)tableView setObjectValue:(id)value forTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    if (tableView == _queueTable) return;
    _tagRows[(NSUInteger)row][[column identifier]] = [value description] ?: @"";
    [self saveTagRows];
    [self updateTagSummary];
}

- (NSMenu *)tableView:(NSTableView *)tableView menuForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    if (tableView != _queueTable || row < 0 || (NSUInteger)row >= _downloadQueue.count) return nil;

    [_queueTable selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    NSDictionary *item = _downloadQueue[(NSUInteger)row];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Queue Item"];
    [menu addItem:MakeMenuItem(@"Copy Link", self, @selector(copySelectedQueueLink:), @"")];

    NSMenuItem *open = MakeMenuItem(@"Open Link in Browser", self, @selector(openSupportedSite:), @"");
    [open setRepresentedObject:[NSURL URLWithString:item[@"link"] ?: @""]];
    [menu addItem:open];

    NSString *status = item[@"status"] ?: @"";
    if ([status isEqualToString:@"Failed"] || [status isEqualToString:@"Cancelled"]) {
        [menu addItem:[NSMenuItem separatorItem]];
        [menu addItem:MakeMenuItem(@"Retry", self, @selector(retryQueuedItem:), @"")];
    }
    return menu;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    if ([notification object] == _queueTable) {
        [_retryQueueBtn setEnabled:([self canRetrySelectedQueueItem] && !_installing)];
    }
}

- (void)copySelectedQueueLink:(id)sender {
    NSInteger row = [_queueTable selectedRow];
    if (row < 0 || (NSUInteger)row >= _downloadQueue.count) return;
    NSString *link = _downloadQueue[(NSUInteger)row][@"link"] ?: @"";
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    [pasteboard clearContents];
    if (![pasteboard setString:link forType:NSPasteboardTypeString]) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.alertStyle = NSAlertStyleCritical;
        alert.messageText = @"Couldn't copy the link";
        alert.informativeText = @"The link couldn't be written to the clipboard.";
        [alert addButtonWithTitle:@"OK"];
        [alert runModal];
    }
}

- (void)retryQueuedItem:(id)sender {
    if (_installing || ![self canRetrySelectedQueueItem]) return;
    NSMutableDictionary *item = _downloadQueue[(NSUInteger)[_queueTable selectedRow]];
    item[@"status"] = @"Queued";
    [_queueTable reloadData];
    [self refreshUI];
    [self startNextQueuedJob];
}

- (void)clearQueue:(id)sender {
    NSMutableArray *remaining = [NSMutableArray array];
    for (NSMutableDictionary *item in _downloadQueue) {
        NSString *status = item[@"status"] ?: @"";
        if ([status isEqualToString:@"Queued"] ||
            [status isEqualToString:@"Downloading"] ||
            item == _activeQueueItem) {
            [remaining addObject:item];
        }
    }
    _downloadQueue = remaining;
    [_queueTable reloadData];
    [self refreshUI];
}

- (void)removeQueuedItem:(id)sender {
    NSInteger row = [_queueTable selectedRow];
    if (row < 0 || (NSUInteger)row >= _downloadQueue.count) return;
    NSMutableDictionary *item = _downloadQueue[(NSUInteger)row];
    if (item == _activeQueueItem || [item[@"status"] isEqualToString:@"Downloading"]) return;
    [_downloadQueue removeObjectAtIndex:(NSUInteger)row];
    [_queueTable reloadData];
    [self refreshUI];
}

- (void)addTagRow:(id)sender {
    [_tagRows addObject:[@{@"key":@"", @"value":@""} mutableCopy]];
    [_tagsTable reloadData];
    [self updateTagSummary];
    [_tagsTable selectRowIndexes:[NSIndexSet indexSetWithIndex:_tagRows.count - 1] byExtendingSelection:NO];
    [_tagsTable editColumn:0 row:_tagRows.count - 1 withEvent:nil select:YES];
}

- (void)removeTagRow:(id)sender {
    NSInteger row = [_tagsTable selectedRow];
    if (row >= 0 && (NSUInteger)row < _tagRows.count) {
        [_tagRows removeObjectAtIndex:(NSUInteger)row];
        [_tagsTable reloadData];
        [self saveTagRows];
        [self updateTagSummary];
    }
}

- (void)duplicateTagRow:(id)sender {
    NSInteger row = [_tagsTable selectedRow];
    if (row < 0 || (NSUInteger)row >= _tagRows.count) return;
    NSDictionary *source = _tagRows[(NSUInteger)row];
    NSDictionary *copy = @{@"key": source[@"key"] ?: @"", @"value": source[@"value"] ?: @""};
    [_tagRows insertObject:[copy mutableCopy] atIndex:(NSUInteger)row + 1];
    [_tagsTable reloadData];
    [_tagsTable selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row + 1] byExtendingSelection:NO];
    [self saveTagRows];
    [self updateTagSummary];
}

- (void)moveTagUp:(id)sender {
    NSInteger row = [_tagsTable selectedRow];
    if (row <= 0 || (NSUInteger)row >= _tagRows.count) return;
    [_tagRows exchangeObjectAtIndex:(NSUInteger)row withObjectAtIndex:(NSUInteger)row - 1];
    [_tagsTable reloadData];
    [_tagsTable selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row - 1] byExtendingSelection:NO];
    [self saveTagRows];
}

- (void)moveTagDown:(id)sender {
    NSInteger row = [_tagsTable selectedRow];
    if (row < 0 || (NSUInteger)row + 1 >= _tagRows.count) return;
    [_tagRows exchangeObjectAtIndex:(NSUInteger)row withObjectAtIndex:(NSUInteger)row + 1];
    [_tagsTable reloadData];
    [_tagsTable selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row + 1] byExtendingSelection:NO];
    [self saveTagRows];
}

- (void)searchTags:(id)sender {
    NSString *query = [[_tagSearchField stringValue]
                       stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!query.length) return;
    NSStringCompareOptions options = NSCaseInsensitiveSearch;
    for (NSUInteger i = 0; i < _tagRows.count; i++) {
        NSDictionary *row = _tagRows[i];
        NSString *key = row[@"key"] ?: @"";
        NSString *value = row[@"value"] ?: @"";
        if ([key rangeOfString:query options:options].location != NSNotFound ||
            [value rangeOfString:query options:options].location != NSNotFound) {
            [_tagsTable selectRowIndexes:[NSIndexSet indexSetWithIndex:i] byExtendingSelection:NO];
            [_tagsTable scrollRowToVisible:(NSInteger)i];
            return;
        }
    }
}

- (void)tagPresetChanged:(id)sender {
    NSInteger index = [_tagPresetPopup indexOfSelectedItem];
    if (index <= 0) return;

    NSArray *keys = nil;
    switch (index) {
        case 1:
            keys = @[@"artist", @"title", @"album", @"album_artist", @"track", @"disc", @"genre", @"date", @"composer", @"comment"];
            break;
        case 2:
            keys = @[@"album", @"album_artist", @"artist", @"title", @"track", @"disc", @"publisher", @"date", @"genre", @"copyright"];
            break;
        case 3:
            keys = @[@"title", @"artist", @"album", @"date", @"genre", @"show", @"episode", @"comment"];
            break;
        case 4:
            keys = @[@"show", @"episode", @"title", @"artist", @"album", @"publisher", @"date", @"genre", @"comment"];
            break;
        default:
            return;
    }

    if (_tagRows.count) {
        NSAlert *alert = [[NSAlert alloc] init];
        [alert setAlertStyle:NSAlertStyleWarning];
        [alert setMessageText:@"Replace current tags?"];
        [alert setInformativeText:@"Applying a preset replaces all current tag fields."];
        [alert addButtonWithTitle:@"Replace"];
        [alert addButtonWithTitle:@"Cancel"];
        if ([alert runModal] != NSAlertFirstButtonReturn) {
            [_tagPresetPopup selectItemAtIndex:0];
            return;
        }
    }

    NSMutableArray *rows = [NSMutableArray array];
    for (NSString *key in keys) {
        [rows addObject:[@{@"key": key, @"value": @""} mutableCopy]];
    }
    _tagRows = rows;
    [_tagPresetPopup selectItemAtIndex:0];
    [_tagsTable reloadData];
    [self saveTagRows];
    [self updateTagSummary];
}

- (void)cleanTagRows:(id)sender {
    NSMutableArray *cleaned = [NSMutableArray array];
    NSMutableSet *seenKeys = [NSMutableSet set];
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
                               @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-."];
    for (NSDictionary *row in _tagRows) {
        NSString *key = [row[@"key"]
                         stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSString *value = [row[@"value"]
                           stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        key = [[key lowercaseString] stringByReplacingOccurrencesOfString:@" " withString:@"_"];
        key = [[key componentsSeparatedByCharactersInSet:[allowed invertedSet]] componentsJoinedByString:@""];
        if (!key.length || !value.length || [seenKeys containsObject:key]) continue;
        [seenKeys addObject:key];
        [cleaned addObject:[@{@"key": key, @"value": value} mutableCopy]];
    }
    _tagRows = cleaned;
    [_tagsTable reloadData];
    [self saveTagRows];
    [self updateTagSummary];
}

- (void)updateTagSummary {
    if (!_tagSummaryLabel) return;
    NSUInteger valid = 0;
    NSMutableSet *keys = [NSMutableSet set];
    NSUInteger duplicates = 0;
    for (NSDictionary *row in _tagRows) {
        NSString *keyValue = row[@"key"] ?: @"";
        NSString *key = [[keyValue stringByTrimmingCharactersInSet:
                          [NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
        NSString *valueValue = row[@"value"] ?: @"";
        NSString *value = [valueValue stringByTrimmingCharactersInSet:
                           [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!key.length || !value.length) continue;
        valid++;
        if ([keys containsObject:key]) duplicates++;
        [keys addObject:key];
    }
    NSString *summary = [NSString stringWithFormat:@"%lu valid tag%@",
                         (unsigned long)valid, valid == 1 ? @"" : @"s"];
    if (duplicates) summary = [summary stringByAppendingFormat:@" · %lu duplicate%@",
                               (unsigned long)duplicates, duplicates == 1 ? @"" : @"s"];
    [_tagSummaryLabel setStringValue:summary];
}

- (void)closeTagsWindow:(id)sender {
    [_tagsWindow makeFirstResponder:nil];
    [self saveTagRows];
    [_tagsWindow orderOut:nil];
}

- (void)windowWillClose:(NSNotification *)notification {
    if ([notification object] == _tagsWindow) {
        [_tagsWindow makeFirstResponder:nil];
        [self saveTagRows];
    }
}

- (void)chooseFolder:(id)sender {
    NSOpenPanel *p = [NSOpenPanel openPanel];
    [p setCanChooseDirectories:YES];
    [p setCanChooseFiles:NO];
    [p setCanCreateDirectories:YES];
    [p setPrompt:@"Choose"];
    [p setDirectoryURL:[NSURL fileURLWithPath:[self outputDir]]];
    [NSApp activateIgnoringOtherApps:YES];
    if ([p runModal] == NSModalResponseOK && [p URL]) {
        [[self prefs] setObject:[[p URL] path] forKey:kOutDir];
        [self updateFolderButton];
    }
}

- (void)actionClicked:(id)sender {
    if (_dl.state == OPStateWorking) { [_dl cancel]; return; }
    [self revealResult];
}

- (void)revealResult {
    NSString *f = _dl.lastFile;
    if (f && [[NSFileManager defaultManager] fileExistsAtPath:f]) {
        [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:f]]];
    } else {
        [[NSWorkspace sharedWorkspace] openFile:[self outputDir]];
    }
}

#pragma mark - Library, history and preferences

- (void)postDownloadNotificationTitle:(NSString *)title body:(NSString *)body {
    if (@available(macOS 10.14, *)) {
        UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
        [center requestAuthorizationWithOptions:(UNAuthorizationOptionAlert | UNAuthorizationOptionSound) completionHandler:^(BOOL granted, NSError *error) {
            if (!granted) return;
            UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];
            content.title = title; content.body = body;
            UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:[[NSUUID UUID] UUIDString] content:content trigger:nil];
            [center addNotificationRequest:request withCompletionHandler:nil];
        }];
    }
}

- (void)showFilenameTemplateSettings:(id)sender {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Filename template";
    alert.informativeText = @"Use yt-dlp fields such as %(title)s, %(uploader)s, %(playlist_title)s and %(ext)s.";
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 340, 24)];
    field.stringValue = [[self prefs] stringForKey:kFilenameTemplate] ?: @"%(title)s.%(ext)s";
    alert.accessoryView = field;
    [alert addButtonWithTitle:@"Save"]; [alert addButtonWithTitle:@"Cancel"];
    if ([alert runModal] == NSAlertFirstButtonReturn && field.stringValue.length) {
        [[self prefs] setObject:field.stringValue forKey:kFilenameTemplate];
        [self flash:@"Filename template saved"];
    }
}

- (void)playLatestDownload:(id)sender {
    NSDictionary *latest = [[[self prefs] arrayForKey:kDownloadHistory] firstObject];
    NSString *path = latest[@"path"];
    if (path.length && [[NSFileManager defaultManager] fileExistsAtPath:path]) {
        [[NSWorkspace sharedWorkspace] openFile:path];
    } else {
        [self flash:@"No playable download in history"];
    }
}

- (void)showDownloadHistory:(id)sender {
    NSArray *history = [[self prefs] arrayForKey:kDownloadHistory] ?: @[];
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = [NSString stringWithFormat:@"Download History (%lu)", (unsigned long)history.count];
    NSMutableString *summary = [NSMutableString string];
    for (NSDictionary *entry in [history subarrayWithRange:NSMakeRange(0, MIN(history.count, 15))]) {
        [summary appendFormat:@"• %@ — %@\n", entry[@"name"] ?: @"Download", entry[@"format"] ?: @""];
    }
    if (!history.count) [summary appendString:@"No downloads yet."];
    alert.informativeText = summary;
    [alert addButtonWithTitle:@"Open Downloads Folder"]; [alert addButtonWithTitle:@"Clear History"]; [alert addButtonWithTitle:@"Close"];
    NSModalResponse result = [alert runModal];
    if (result == NSAlertFirstButtonReturn) [self menuOpenFolder:nil];
    else if (result == NSAlertSecondButtonReturn) [[self prefs] removeObjectForKey:kDownloadHistory];
}

#pragma mark - Menu bar actions

- (void)menuClipboard:(id)sender {
    NSString *s = [[NSPasteboard generalPasteboard] stringForType:NSPasteboardTypeString];
    if (!s) {
        [_dl failWithMessage:@"The clipboard has no text. Copy a supported media link first."];
        return;
    }
    [self beginDownload:s];
}

- (void)menuShowWindow:(id)sender { [self showWindow]; }

- (void)menuFormat:(NSMenuItem *)sender  { if (![self isBusy]) [self setFormatIndex:[sender tag]]; }

- (void)menuQuality:(NSMenuItem *)sender { if (![self isBusy]) [self setQualityIndex:[sender tag]]; }

- (void)menuOpenFolder:(id)sender { [[NSWorkspace sharedWorkspace] openFile:[self outputDir]]; }

- (void)checkForUpdates:(id)sender {
    if (_updateCheckInProgress) return;

    NSURL *url = [NSURL URLWithString:@"https://api.github.com/repos/vexitocin/opiumdl/releases/latest"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                          cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                      timeoutInterval:30.0];
    [request setValue:@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];
    [request setValue:@"Opium-Updater" forHTTPHeaderField:@"User-Agent"];

    _updateCheckInProgress = YES;
    [_updateMenuItem setTitle:@"Checking for Opium Updates…"];
    [_updateMenuItem setEnabled:NO];

    _updateCheckTask = [[NSURLSession sharedSession]
        dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            NSDictionary *release = nil;
            NSString *failure = nil;
            if (error) {
                failure = [NSString stringWithFormat:@"Couldn't check for updates: %@", error.localizedDescription];
            } else if (![response isKindOfClass:[NSHTTPURLResponse class]] ||
                       [(NSHTTPURLResponse *)response statusCode] != 200) {
                failure = @"GitHub did not return a valid release.";
            } else if (data.length == 0) {
                failure = @"GitHub returned an empty release response.";
            } else {
                NSError *jsonError = nil;
                id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
                if (![json isKindOfClass:[NSDictionary class]]) {
                    failure = jsonError
                        ? [NSString stringWithFormat:@"Couldn't read the release information: %@", jsonError.localizedDescription]
                        : @"GitHub returned invalid release information.";
                } else {
                    release = json;
                }
            }

            dispatch_async(dispatch_get_main_queue(), ^{
                self->_updateCheckTask = nil;
                if (failure) {
                    [self finishUpdateCheck];
                    [self showUpdateError:failure];
                    return;
                }
                [self handleLatestRelease:release];
            });
        }];
    [_updateCheckTask resume];
}

- (void)handleLatestRelease:(NSDictionary *)release {
    NSString *tag = [release[@"tag_name"] isKindOfClass:[NSString class]] ? release[@"tag_name"] : nil;
    NSArray *latestVersion = tag ? OPVersionComponents(tag) : nil;
    NSString *installed = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    NSArray *installedVersion = OPVersionComponents(installed);
    if (!latestVersion || !installedVersion) {
        [self finishUpdateCheck];
        [self showUpdateError:@"The installed or published version number is invalid."];
        return;
    }

    if (OPCompareVersions(latestVersion, installedVersion) != NSOrderedDescending) {
        [self finishUpdateCheck];
        NSAlert *alert = [[NSAlert alloc] init];
        [alert setAlertStyle:NSAlertStyleInformational];
        [alert setMessageText:@"Opium is up to date"];
        [alert setInformativeText:[NSString stringWithFormat:@"You're running version %@.", installed]];
        [alert addButtonWithTitle:@"OK"];
        [alert runModal];
        return;
    }

    NSString *packageURLString = nil;
    NSArray *assets = [release[@"assets"] isKindOfClass:[NSArray class]] ? release[@"assets"] : @[];
    for (NSDictionary *asset in assets) {
        if ([asset isKindOfClass:[NSDictionary class]] &&
            [asset[@"name"] isKindOfClass:[NSString class]] &&
            [asset[@"name"] isEqualToString:@"Opium.pkg"] &&
            [asset[@"browser_download_url"] isKindOfClass:[NSString class]]) {
            packageURLString = asset[@"browser_download_url"];
            break;
        }
    }

    NSURL *packageURL = packageURLString ? [NSURL URLWithString:packageURLString] : nil;
    if (!packageURL || ![[packageURL.scheme lowercaseString] isEqualToString:@"https"] ||
        ![[packageURL.host lowercaseString] isEqualToString:@"github.com"]) {
        [self finishUpdateCheck];
        [self showUpdateError:@"The latest GitHub release does not contain a valid Opium.pkg asset."];
        return;
    }

    NSAlert *alert = [[NSAlert alloc] init];
    [alert setAlertStyle:NSAlertStyleInformational];
    [alert setMessageText:[NSString stringWithFormat:@"Opium %@ is available", tag]];
    [alert setInformativeText:[NSString stringWithFormat:
        @"You're running %@. Download the installer package and open it to install the update?",
        installed]];
    [alert addButtonWithTitle:@"Download & Open Installer"];
    [alert addButtonWithTitle:@"Cancel"];
    if ([alert runModal] == NSAlertFirstButtonReturn) {
        [self downloadUpdateFromURL:packageURL version:tag];
    } else {
        [self finishUpdateCheck];
    }
}

- (void)downloadUpdateFromURL:(NSURL *)url version:(NSString *)version {
    [_updateMenuItem setTitle:@"Downloading Opium Update…"];
    _updateDownloadTask = [[NSURLSession sharedSession]
        downloadTaskWithURL:url
        completionHandler:^(NSURL *location, NSURLResponse *response, NSError *error) {
            NSString *failure = nil;
            NSURL *savedPackage = nil;
            if (error) {
                failure = [NSString stringWithFormat:@"Couldn't download the update: %@", error.localizedDescription];
            } else if (![response isKindOfClass:[NSHTTPURLResponse class]] ||
                       [(NSHTTPURLResponse *)response statusCode] != 200) {
                failure = @"The update download did not complete successfully.";
            } else {
                NSArray *downloadDirs = NSSearchPathForDirectoriesInDomains(NSDownloadsDirectory, NSUserDomainMask, YES);
                NSString *downloadDir = downloadDirs.count ? downloadDirs[0] :
                    [NSHomeDirectory() stringByAppendingPathComponent:@"Downloads"];
                NSString *filename = [NSString stringWithFormat:@"Opium-%@-%@.pkg",
                                      version, [[NSUUID UUID] UUIDString]];
                NSURL *directoryURL = [NSURL fileURLWithPath:downloadDir isDirectory:YES];
                savedPackage = [directoryURL URLByAppendingPathComponent:filename];
                NSError *fileError = nil;
                if (![[NSFileManager defaultManager] createDirectoryAtURL:directoryURL
                                              withIntermediateDirectories:YES
                                                               attributes:nil
                                                                    error:&fileError] ||
                    ![[NSFileManager defaultManager] moveItemAtURL:location
                                                             toURL:savedPackage
                                                             error:&fileError]) {
                    failure = [NSString stringWithFormat:@"Couldn't save the update package: %@",
                               fileError.localizedDescription ?: @"Unknown file error."];
                    savedPackage = nil;
                }
            }

            dispatch_async(dispatch_get_main_queue(), ^{
                self->_updateDownloadTask = nil;
                [self finishUpdateCheck];
                if (failure) {
                    [self showUpdateError:failure];
                    return;
                }
                if (![[NSWorkspace sharedWorkspace] openURL:savedPackage]) {
                    [self showUpdateError:[NSString stringWithFormat:
                        @"The package was downloaded to %@, but macOS couldn't open Installer.",
                        savedPackage.path]];
                }
            });
        }];
    [_updateDownloadTask resume];
}

- (void)finishUpdateCheck {
    _updateCheckInProgress = NO;
    [_updateMenuItem setTitle:@"Check for Opium Updates…"];
    [_updateMenuItem setEnabled:YES];
}

- (void)showUpdateError:(NSString *)message {
    NSAlert *alert = [[NSAlert alloc] init];
    [alert setAlertStyle:NSAlertStyleCritical];
    [alert setMessageText:@"Opium Update"];
    [alert setInformativeText:message];
    [alert addButtonWithTitle:@"OK"];
    [alert runModal];
}

- (void)menuInstall:(id)sender {
    if ([self isBusy]) return;
    _installing = YES;
    _installMsg = @"Updating components";
    _installFrac = -1;
    [self refreshUI];
    [self runInstallForce:YES then:nil];
}

- (void)menuToggleDock:(id)sender {
    BOOL hide = ![[self prefs] boolForKey:kHideDock];
    [[self prefs] setBool:hide forKey:kHideDock];
    [self applyDockPolicy];
    if (!hide) [NSApp activateIgnoringOtherApps:YES];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    SEL a = [item action];
    if (a == @selector(menuClipboard:)) return ![self isBusy];
    if (a == @selector(menuFormat:) || a == @selector(menuQuality:)) return ![self isBusy];
    if (a == @selector(checkForUpdates:)) return !_updateCheckInProgress;
    return YES;
}

@end
