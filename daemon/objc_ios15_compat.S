//
//  objc_ios15_compat.S
//  ndivcamrecv
//
//  iOS 15.0+ compatibility thunks for libndi_ios.a.
//  NDI SDK v6 static objects were compiled with -miphoneos-version-min=16.0, emitting
//  calls to Xcode 14's register-specialized ARC entrypoints (_objc_release_xN /
//  _objc_retain_xN). On iOS 15.0 - 15.8.x, libobjc.A.dylib only exports _objc_release
//  and _objc_retain. Defining private_extern thunks resolves those symbols locally
//  inside ndivcamrecv and tail-calls standard _objc_release / _objc_retain.
//

#if defined(__arm64__) || defined(__aarch64__)

.macro OBJC_RELEASE_THUNK reg
    .text
    .align 2
    .private_extern _objc_release_x\reg
_objc_release_x\reg:
    mov x0, x\reg
    b _objc_release
.endm

.macro OBJC_RETAIN_THUNK reg
    .text
    .align 2
    .private_extern _objc_retain_x\reg
_objc_retain_x\reg:
    mov x0, x\reg
    b _objc_retain
.endm

OBJC_RELEASE_THUNK 1
OBJC_RELEASE_THUNK 2
OBJC_RELEASE_THUNK 3
OBJC_RELEASE_THUNK 4
OBJC_RELEASE_THUNK 5
OBJC_RELEASE_THUNK 6
OBJC_RELEASE_THUNK 7
OBJC_RELEASE_THUNK 8
OBJC_RELEASE_THUNK 9
OBJC_RELEASE_THUNK 10
OBJC_RELEASE_THUNK 11
OBJC_RELEASE_THUNK 12
OBJC_RELEASE_THUNK 13
OBJC_RELEASE_THUNK 14
OBJC_RELEASE_THUNK 15
OBJC_RELEASE_THUNK 19
OBJC_RELEASE_THUNK 20
OBJC_RELEASE_THUNK 21
OBJC_RELEASE_THUNK 22
OBJC_RELEASE_THUNK 23
OBJC_RELEASE_THUNK 24
OBJC_RELEASE_THUNK 25
OBJC_RELEASE_THUNK 26
OBJC_RELEASE_THUNK 27
OBJC_RELEASE_THUNK 28

OBJC_RETAIN_THUNK 1
OBJC_RETAIN_THUNK 2
OBJC_RETAIN_THUNK 3
OBJC_RETAIN_THUNK 4
OBJC_RETAIN_THUNK 5
OBJC_RETAIN_THUNK 6
OBJC_RETAIN_THUNK 7
OBJC_RETAIN_THUNK 8
OBJC_RETAIN_THUNK 9
OBJC_RETAIN_THUNK 10
OBJC_RETAIN_THUNK 11
OBJC_RETAIN_THUNK 12
OBJC_RETAIN_THUNK 13
OBJC_RETAIN_THUNK 14
OBJC_RETAIN_THUNK 15
OBJC_RETAIN_THUNK 19
OBJC_RETAIN_THUNK 20
OBJC_RETAIN_THUNK 21
OBJC_RETAIN_THUNK 22
OBJC_RETAIN_THUNK 23
OBJC_RETAIN_THUNK 24
OBJC_RETAIN_THUNK 25
OBJC_RETAIN_THUNK 26
OBJC_RETAIN_THUNK 27
OBJC_RETAIN_THUNK 28

#endif
