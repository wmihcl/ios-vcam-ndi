//
//  NDIVBridge.m
//  NDIVCam
//
//  Cross process transport between SpringBoard (producer) and mediaserverd
//  (consumer). POSIX shared memory is preferred, plain files are used as a
//  fallback in case the daemon sandbox refuses shm_open().
//

#import "NDIVCam.h"

#import <fcntl.h>
#import <stdio.h>
#import <sys/mman.h>
#import <sys/stat.h>
#import <unistd.h>
#import <notify.h>

NSString *NDIVProcessName(void) {
    return [[NSProcessInfo processInfo] processName] ?: @"";
}

void NDIVTrace(NSString *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
    if (!message) {
        return;
    }

    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.dateFormat = @"MM-dd HH:mm:ss.SSS";
    NSString *line = [NSString stringWithFormat:@"%@ [%@:%d] %@\n",
                      [formatter stringFromDate:[NSDate date]],
                      NDIVProcessName(), (int)getpid(), message];

    // open(O_CREAT) works under the default-deny sandbox of SpringBoard/mediaserverd,
    // plain fopen("a") does not.
    NDIVEnsureStateDir();
    int fd = open(NDIVTracePath, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) {
        const char *bytes = line.UTF8String;
        write(fd, bytes, strlen(bytes));
        close(fd);
    }
    NSLog(@"[NDIVCam] %@", message);
}

BOOL NDIVIsMediaserverd(void) {
    NSString *name = NDIVProcessName();
    return [name isEqualToString:@"mediaserverd"] || [name isEqualToString:@"applecamerad"];
}

void NDIVEnsureStateDir(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        // Two directories are needed: the Media one is reachable from sandboxed apps,
        // while /private/var/tmp/ndivcam is the one mediaserverd is allowed to open.
        NSString *directories[] = { @NDIVStateDir, @"/private/var/tmp/ndivcam" };
        for (size_t i = 0; i < sizeof(directories) / sizeof(directories[0]); i++) {
            NSString *directory = directories[i];
            if (![fm fileExistsAtPath:directory]) {
                // 0x1FF == 0777: every participant (root daemon, Settings bundle running
                // as mobile, mediaserverd) must be able to add files here.
                [fm createDirectoryAtPath:directory
              withIntermediateDirectories:YES
                               attributes:@{ NSFilePosixPermissions: @0777 }
                                    error:NULL];
            }
            chmod(directory.fileSystemRepresentation, 0777);
        }
    });
}

/// Path of the preferences plist used by the *Settings bundle*.
///
/// On rootless/roothide (iOS 15.0 - 17.x) the jailbreak root is a randomised mount point:
/// Settings writes into its redirected .jbroot-XXXX/var/mobile/Library/Preferences/
/// (under AppGroup on Dopamine 2 RootHide, or Bundle/Application on older RootHide v1),
/// while a launchd daemon opening /private/var/mobile/Library/Preferences lands on rootfs.
/// Enumerating both roots and resolving either an existing plist OR an existing
/// .jbroot-XXXX/.../Preferences directory ensures Settings and ndivcamrecv agree even on
/// a brand-new install before the first toggle is written.
NSString *NDIVPreferencesPath(void) {
    static NSString *cached = nil;
    static NSLock *cacheLock = nil;
    static dispatch_once_t lockOnce;
    dispatch_once(&lockOnce, ^{
        cacheLock = [[NSLock alloc] init];
    });

    NSFileManager *fm = [NSFileManager defaultManager];

    [cacheLock lock];
    if (cached) {
        NSString *parentDir = [cached stringByDeletingLastPathComponent];
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:cached] ||
            ([cached rangeOfString:@".jbroot-"].location != NSNotFound &&
             [fm fileExistsAtPath:parentDir isDirectory:&isDir] && isDir)) {
            NSString *result = cached;
            [cacheLock unlock];
            return result;
        }
        NDIVTrace(@"prefs path vanished (respring?), re-resolving: %@", cached);
        cached = nil;
    }

    {
        NSString *roots[] = {
            @"/private/var/mobile/Containers/Shared/AppGroup",
            @"/var/mobile/Containers/Shared/AppGroup",
            @"/rootfs/private/var/mobile/Containers/Shared/AppGroup",
            @"/private/var/containers/Bundle/Application",
            @"/var/containers/Bundle/Application",
            @"/rootfs/private/var/containers/Bundle/Application",
        };
        NSString *bestExistingFile = nil;
        NSDate *bestFileDate = nil;
        NSString *bestExistingDirTarget = nil;
        NSDate *bestDirDate = nil;

        for (size_t r = 0; r < sizeof(roots) / sizeof(roots[0]); r++) {
            NSString *rootDir = roots[r];
            if (![fm fileExistsAtPath:rootDir]) {
                continue;
            }
            NSArray<NSString *> *entries = [fm contentsOfDirectoryAtPath:rootDir error:NULL];
            for (NSString *entry in entries) {
                if (![entry hasPrefix:@".jbroot-"]) {
                    continue;
                }
                NSString *jbRootPath = [rootDir stringByAppendingPathComponent:entry];
                NSString *prefsDir = [jbRootPath stringByAppendingPathComponent:@"var/mobile/Library/Preferences"];
                BOOL isDir = NO;
                if (![fm fileExistsAtPath:prefsDir isDirectory:&isDir] || !isDir) {
                    continue;
                }
                NSString *candidate = [prefsDir stringByAppendingPathComponent:@"com.ndivcam.tweak.plist"];
                if ([fm fileExistsAtPath:candidate]) {
                    NSDictionary *attrs = [fm attributesOfItemAtPath:candidate error:NULL];
                    NSDate *mtime = attrs[NSFileModificationDate] ?: [NSDate distantPast];
                    if (!bestExistingFile || [mtime compare:bestFileDate] == NSOrderedDescending) {
                        bestExistingFile = candidate;
                        bestFileDate = mtime;
                    }
                } else {
                    NSDictionary *attrs = [fm attributesOfItemAtPath:prefsDir error:NULL];
                    NSDate *mtime = attrs[NSFileModificationDate] ?: [NSDate distantPast];
                    if (!bestExistingDirTarget || [mtime compare:bestDirDate] == NSOrderedDescending) {
                        bestExistingDirTarget = candidate;
                        bestDirDate = mtime;
                    }
                }
            }
        }

        if (bestExistingFile) {
            cached = bestExistingFile;
            NDIVTrace(@"prefs resolved via jbroot plist: %@", cached);
            [cacheLock unlock];
            return cached;
        }
        if (bestExistingDirTarget) {
            cached = bestExistingDirTarget;
            NDIVTrace(@"prefs resolved via jbroot dir (first run): %@", cached);
            [cacheLock unlock];
            return cached;
        }

        cached = @NDIVPrefsPath;
        NDIVTrace(@"prefs resolved via default path: %@", cached);
    }

    NSString *result = cached;
    [cacheLock unlock];
    return result;
}

@interface NDIVBridge () {
    void *_map;
    size_t _mapSize;
    int _fd;
    int _transport;
    int _writeCursor;
    char _lastPreviewStamp[32];
}
@end

@implementation NDIVBridge

+ (instancetype)shared {
    static NDIVBridge *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        instance = [[NDIVBridge alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _fd = -1;
        _transport = -1;
        _writeCursor = -1;
    }
    return self;
}

#pragma mark - Transport helpers

static const char *NDIVCandidatePath(int index) {
    switch (index) {
        case 0: return NDIVFilePathA;
        case 1: return NDIVFilePathB;
        case 2: return NDIVFilePathC;
        default: return NULL;
    }
}

/// POSIX shared memory lives in a kernel namespace instead of the filesystem: no
/// sandbox rule and no roothide path redirect can make the producer and the consumer
/// disagree on where the frames are. It is therefore tried first.
#define NDIVShmTransport (-1)

static int NDIVOpenCandidate(int index, BOOL create) {
    if (index == NDIVShmTransport) {
        return shm_open(NDIVShmName, O_RDWR | (create ? O_CREAT : 0), 0666);
    }
    const char *path = NDIVCandidatePath(index);
    if (!path) {
        return -1;
    }
    if (create) {
        NDIVEnsureStateDir();
    }
    return open(path, O_RDWR | (create ? O_CREAT : 0), 0666);
}

- (BOOL)_mapCandidate:(int)index create:(BOOL)create {
    size_t need = NDIVTotalSize();
    int fd = NDIVOpenCandidate(index, create);
    if (fd < 0) {
        NDIVTrace(@"bridge open failed (index %d, create %d): errno %d", index, create, errno);
        return NO;
    }

    if (create) {
        if (ftruncate(fd, (off_t)need) != 0) {
            NDIVTrace(@"bridge ftruncate failed: errno %d", errno);
            close(fd);
            return NO;
        }
        fchmod(fd, 0666);
    }

    struct stat st;
    if (fstat(fd, &st) != 0 || (size_t)st.st_size < need) {
        NDIVTrace(@"bridge fstat/size failed: size %lld, need %zu", (long long)st.st_size, need);
        close(fd);
        return NO;
    }

    // The file is created by root but mapped by root-owned processes here;
    // /var/tmp is 1777 so the daemon creates it. No extra perms needed.
    void *map = mmap(NULL, need, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (map == MAP_FAILED) {
        NDIVTrace(@"bridge mmap failed: errno %d", errno);
        close(fd);
        return NO;
    }

    _map = map;
    _mapSize = need;
    _fd = fd;
    _transport = index;

    NDIVBridgeHeader *header = (NDIVBridgeHeader *)map;
    if (!create && (header->magic != NDIVMagic || header->version != NDIVVersion)) {
        munmap(map, need);
        close(fd);
        _map = NULL;
        _mapSize = 0;
        _fd = -1;
        _transport = -1;
        return NO;
    }
    if (create || header->magic != NDIVMagic || header->version != NDIVVersion) {
        memset(map, 0, need);
        header->magic = NDIVMagic;
        header->version = NDIVVersion;
        header->transport = index;
        header->readyIndex = -1;
    }
    return YES;
}

- (BOOL)attachExisting {
    if (_map) {
        return YES;
    }
    // Pick the newest valid bridge rather than the first that opens: a leftover file
    // from an older install would otherwise win over the one the daemon is writing.
    int bestIndex = -1;
    struct stat best = {0};
    for (int i = 0; i < 3; i++) {
        const char *path = NDIVCandidatePath(i);
        struct stat st;
        if (!path || stat(path, &st) != 0) {
            continue;
        }
        if (bestIndex < 0 || st.st_mtime > best.st_mtime) {
            bestIndex = i;
            best = st;
        }
    }
    if (bestIndex < 0) {
        return NO;
    }
    if ([self _mapCandidate:bestIndex create:NO]) {
        return YES;
    }
    // The newest one failed to map; fall back to whatever else opens.
    for (int i = 0; i < 3; i++) {
        if (i != bestIndex && [self _mapCandidate:i create:NO]) {
            return YES;
        }
    }
    // Shared memory is the last resort: on Darwin a POSIX shm object is owned by the
    // uid that created it, so every other process (mediaserverd runs as a different
    // user) gets EPERM on it. Files stay the primary transport for that reason.
    return [self _mapCandidate:NDIVShmTransport create:NO];
}

- (BOOL)createOrAttach {
    if (_map) {
        return YES;
    }
    // The file bridge is what mediaserverd reads, so the producer always creates the
    // canonical file (/private/var/tmp/ndivcam, candidate 0) instead of attaching to
    // whatever stale copy an older install left behind somewhere else.
    for (int i = 0; i < 3; i++) {
        if ([self _mapCandidate:i create:YES]) {
            return YES;
        }
    }
    return [self _mapCandidate:NDIVShmTransport create:YES];
}

- (void)detach {
    if (_map) {
        munmap(_map, _mapSize);
        _map = NULL;
        _mapSize = 0;
    }
    if (_fd >= 0) {
        close(_fd);
        _fd = -1;
    }
    _transport = -1;
}

- (BOOL)mapped {
    return _map != NULL;
}

- (NDIVBridgeHeader *)header {
    return (NDIVBridgeHeader *)_map;
}

- (NSString *)transportDescription {
    if (_transport == NDIVShmTransport) {
        return [NSString stringWithFormat:@"shm:%s", NDIVShmName];
    }
    const char *path = NDIVCandidatePath(_transport);
    return path ? [NSString stringWithFormat:@"file:%s", path] : @"none";
}

#pragma mark - Producer

- (uint8_t *)beginWrite {
    if (!_map) {
        return NULL;
    }
    _writeCursor = (_writeCursor + 1) % NDIVSlotCount;
    return (uint8_t *)_map + NDIVPayloadOffset() + (size_t)_writeCursor * NDIVSlotBytes;
}

- (void)commitFrameWidth:(int32_t)width height:(int32_t)height stride:(int32_t)stride {
    NDIVBridgeHeader *header = [self header];
    if (!header || _writeCursor < 0) {
        return;
    }
    header->slotWidth[_writeCursor] = width;
    header->slotHeight[_writeCursor] = height;
    header->slotStride[_writeCursor] = stride;

    __atomic_add_fetch(&header->frames, 1, __ATOMIC_RELAXED);
    __atomic_add_fetch(&header->seq, 1, __ATOMIC_RELEASE);
    __atomic_store_n(&header->readyIndex, _writeCursor, __ATOMIC_RELEASE);
}

#pragma mark - Consumer

- (uint8_t *)latestFrameWidth:(int32_t *)width height:(int32_t *)height stride:(int32_t *)stride {
    NDIVBridgeHeader *header = [self header];
    if (!header) {
        return NULL;
    }
    int32_t index = __atomic_load_n(&header->readyIndex, __ATOMIC_ACQUIRE);
    if (index < 0 || index >= NDIVSlotCount) {
        return NULL;
    }
    int32_t slotW = header->slotWidth[index];
    int32_t slotH = header->slotHeight[index];
    int32_t slotS = header->slotStride[index];
    if (slotW <= 0 || slotH <= 0 || slotS <= 0) {
        return NULL;
    }
    if (width) *width = slotW;
    if (height) *height = slotH;
    if (stride) *stride = slotS;
    return (uint8_t *)_map + NDIVPayloadOffset() + (size_t)index * NDIVSlotBytes;
}

#pragma mark - State

- (void)setEnabled:(BOOL)enabled mirror:(BOOL)mirror {
    NDIVBridgeHeader *header = [self header];
    if (!header) {
        return;
    }
    __atomic_store_n(&header->mirror, mirror ? 1 : 0, __ATOMIC_RELAXED);
    __atomic_store_n(&header->enabled, enabled ? 1 : 0, __ATOMIC_RELEASE);

    notify_post(NDIVNotifyReload);
}

- (void)setSourceName:(NSString *)name {
    NDIVBridgeHeader *header = [self header];
    if (!header) {
        return;
    }
    const char *utf8 = name.UTF8String ?: "";
    strlcpy(header->sourceName, utf8, sizeof(header->sourceName));
}

- (void)setStatus:(NSString *)message connected:(BOOL)connected {
    NDIVBridgeHeader *header = [self header];
    if (!header) {
        return;
    }
    const char *utf8 = message.UTF8String ?: "";
    strlcpy(header->message, utf8, sizeof(header->message));
    __atomic_store_n(&header->connected, connected ? 1 : 0, __ATOMIC_RELEASE);
}

- (void)setFrameRate:(int32_t)fps {
    NDIVBridgeHeader *header = [self header];
    if (!header) {
        return;
    }
    __atomic_store_n(&header->fps, fps, __ATOMIC_RELAXED);
}

@end
