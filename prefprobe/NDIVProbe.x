// Diagnostic probe: is this process injected by ellekit, what classes exist,
// does PreferenceLoader load, and can the NDIVCamPrefs bundle be loaded?
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <fcntl.h>
#import <unistd.h>
#import <mach-o/dyld.h>

static void ndp(NSString *s) {
    NSData *d = [[s stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
    int fd = open("/var/tmp/ndivprobe.log", O_WRONLY | O_CREAT | O_APPEND, 0666);
    if (fd >= 0) { write(fd, d.bytes, d.length); close(fd); }
}

static IMP g_origSpec = NULL;
static id probeSpecifiers(id self, SEL _cmd) {
    @try {
        ndp([NSString stringWithFormat:@"specifiers called on %@ (pid %d)", NSStringFromClass([self class]), getpid()]);
    } @catch (NSException *e) {}
    if (g_origSpec) return ((id (*)(id, SEL))g_origSpec)(self, _cmd);
    return nil;
}

static Class hookClass(NSString *name) {
    Class c = objc_getClass(name.UTF8String);
    if (!c) { ndp([NSString stringWithFormat:@"class %@: NO", name]); return nil; }
    Class sup = class_getSuperclass(c);
    Method m = class_getInstanceMethod(c, sel_registerName("specifiers"));
    Method ms = sup ? class_getInstanceMethod(sup, sel_registerName("specifiers")) : NULL;
    ndp([NSString stringWithFormat:@"class %@: YES super=%@ ownSpec=%d sameAsSuper=%d seltypes=%s",
         name, sup ? NSStringFromClass(sup) : @"nil",
         (m && ms && method_getImplementation(m) != method_getImplementation(ms)) ? 1 : 0,
         (m && ms && method_getImplementation(m) == method_getImplementation(ms)) ? 1 : 0,
         m ? method_getTypeEncoding(m) : "(null)"]);
    if (c && !g_origSpec && m) {
        g_origSpec = method_setImplementation(m, (IMP)probeSpecifiers);
        ndp([NSString stringWithFormat:@"hooked -[%@ specifiers] via method_setImplementation orig=%p", name, g_origSpec]);
    }
    return c;
}

%ctor {
    @try {
        ndp([NSString stringWithFormat:@"=== ctor pid=%d bundle=%@", getpid(), [[NSBundle mainBundle] bundleIdentifier]]);

        int n = _dyld_image_count();
        for (int i = 0; i < n; i++) {
            const char *nm = _dyld_get_image_name(i);
            if (!nm) continue;
            NSString *s = [NSString stringWithUTF8String:nm];
            if ([s rangeOfString:@"TweakInject"].location != NSNotFound ||
                [s rangeOfString:@"PreferenceLoader"].location != NSNotFound ||
                [s rangeOfString:@"ellekit"].location != NSNotFound ||
                [s rangeOfString:@"libprefs"].location != NSNotFound ||
                [s rangeOfString:@"CydiaSubstrate"].location != NSNotFound ||
                [s rangeOfString:@"libsubstrate"].location != NSNotFound)
                ndp([NSString stringWithFormat:@"image[%d]=%@", i, s]);
        }

        Class c1 = hookClass(@"PSUIPrefsListController");
        if (!c1) c1 = hookClass(@"PrefsListController");
        if (!c1) c1 = hookClass(@"PSGGeneralController");
        if (c1) {
            NSArray *sels = @[@"specifiers", @"reloadSpecifiers", @"loadSpecifiersFromPlistName:target:",
                              @"controllerForSpecifier:", @"lazyLoadBundle:", @"_specifierID",
                              @"getGroup:row:ofSpecifierID:", @"indexOfGroup:", @"specifiersInGroup:"];
            NSMutableArray *r = [NSMutableArray array];
            for (NSString *s in sels) if ([c1 instancesRespondToSelector:NSSelectorFromString(s)]) [r addObject:s];
            ndp([NSString stringWithFormat:@"%@ responds to: %@", NSStringFromClass(c1), [r componentsJoinedByString:@","]]);
        }
        hookClass(@"PSListController");

        unsigned int cc = 0;
        Class *list = objc_copyClassList(&cc);
        NSMutableArray *hits = [NSMutableArray array];
        for (unsigned i = 0; i < cc && i < 80000; i++) {
            const char *cn = class_getName(list[i]);
            if (!cn) continue;
            NSString *s = [NSString stringWithUTF8String:cn];
            if ([s rangeOfString:@"PrefsList"].location != NSNotFound ||
                [s rangeOfString:@"UIPrefs"].location != NSNotFound ||
                [s rangeOfString:@"Settings"].location != NSNotFound)
                [hits addObject:s];
        }
        if (list) free(list);
        ndp([NSString stringWithFormat:@"class hits (%lu): %@", (unsigned long)hits.count, [hits componentsJoinedByString:@", "]]);

        NSBundle *b = [NSBundle bundleWithPath:@"/var/jb/Library/PreferenceBundles/NDIVCamPrefs.bundle"];
        ndp([NSString stringWithFormat:@"bundle=%@ exists=%d", b, [[NSFileManager defaultManager] fileExistsAtPath:@"/var/jb/Library/PreferenceBundles/NDIVCamPrefs.bundle"]]);
        if (b) ndp([NSString stringWithFormat:@"bundle load=%d", [b load]]);
        ndp([NSString stringWithFormat:@"NSClassFromString(NDIVRootListController)=%@", NSClassFromString(@"NDIVRootListController")]);

        void *h = dlopen("/var/jb/Library/PreferenceBundles/NDIVCamPrefs.bundle/NDIVCamPrefs", RTLD_NOW);
        ndp([NSString stringWithFormat:@"dlopen prefbin=%p err=%s", h, dlerror()]);
        if (h) ndp([NSString stringWithFormat:@"after dlopen class=%@", NSClassFromString(@"NDIVRootListController")]);

        ndp([NSString stringWithFormat:@"spec exists=%d", [[NSFileManager defaultManager] fileExistsAtPath:@"/var/jb/Library/PreferenceLoader/Preferences/NDIVCam.plist"]]);
    } @catch (NSException *e) {
        ndp([NSString stringWithFormat:@"EXCEPTION %@", e]);
    }
}
