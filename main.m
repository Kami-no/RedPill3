//
//  main.m
//  RedPill standalone test runner
//

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <sys/time.h>

static NSUInteger g_total = 0;
static NSUInteger g_passed = 0;
static NSUInteger g_errors = 0;
static NSMutableArray *g_failDetails = nil;

static NSMutableArray *collectTestMethods(Class cls) {
    NSMutableArray *names = [NSMutableArray array];
    unsigned int mcount = 0;
    Method *mlist = class_copyMethodList(cls, &mcount);
    for (unsigned int i = 0; i < mcount; i++) {
        SEL sel = method_getName(mlist[i]);
        NSString *name = NSStringFromSelector(sel);
        if ([name hasPrefix:@"test"] && ![name hasSuffix:@":"]) {
            [names addObject:name];
        }
    }
    free(mlist);
    return names;
}

static double now_ms(void) {
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return tv.tv_sec * 1000.0 + tv.tv_usec / 1000.0;
}

static void runOneTest(id instance, NSString *testName, NSUInteger testNum, NSUInteger totalTests) {
    double start = now_ms();
    fprintf(stderr, "\n  [%lu/%lu] %s", (unsigned long)testNum, (unsigned long)totalTests, [testName UTF8String]);
    fflush(stderr);

    @try {
        if ([instance respondsToSelector:@selector(setUp)]) {
            [instance performSelector:@selector(setUp)];
        }
        SEL sel = NSSelectorFromString(testName);
        // The IMP cast below assumes a void-(id, SEL) signature; verify it
        // instead of silently mis-calling a test method with a return value.
        Method m = class_getInstanceMethod([instance class], sel);
        const char *types = method_getTypeEncoding(m);
        if (types == NULL || types[0] != 'v') {
            @throw [NSException exceptionWithName:@"XCTInvalidTest"
                                          reason:[NSString stringWithFormat:@"Test method %@ must return void", testName]
                                        userInfo:@{}];
        }
        IMP imp = [instance methodForSelector:sel];
        void (*func)(id, SEL) = (void (*)(id, SEL))imp;
        func(instance, sel);
        double elapsed = now_ms() - start;
        g_passed++;
        fprintf(stderr, " (%.0fms OK)", elapsed);
    } @catch (NSException *exc) {
        g_errors++;
        [g_failDetails addObject:[NSString stringWithFormat:
            @"FAIL: %@::%s — %@", NSStringFromClass([instance class]), [testName UTF8String], exc.reason]];
        fprintf(stderr, " (%.0fms FAIL: %s)", now_ms() - start, [exc.reason UTF8String]);
    } @finally {
        // Always run tearDown, including when the test threw (was skipped
        // on the failure path before — asymmetric lifecycle).
        @try {
            if ([instance respondsToSelector:@selector(tearDown)]) {
                [instance performSelector:@selector(tearDown)];
            }
        } @catch (NSException *exc) {
            // A throwing tearDown must not mask the original result
            fprintf(stderr, " [tearDown exception: %s]", [exc.reason UTF8String]);
        }
    }

    fflush(stderr);
}

static void runTestClass(Class cls, const char *className) {
    if (!cls) return;

    NSMutableArray *names = collectTestMethods(cls);
    NSUInteger count = names.count;
    if (count == 0) return;

    g_total += count;
    fprintf(stderr, "\n  %s: %lu tests\n", className, (unsigned long)count);

    for (NSUInteger i = 0; i < count; i++) {
        @autoreleasepool {
            id instance = [[cls alloc] init];
            runOneTest(instance, names[i], g_total - count + i + 1, g_total);
        }
    }
}

int main(int argc, char *argv[]) {
    g_failDetails = [NSMutableArray array];

    fprintf(stderr, "=== RedPill Tests ===\n\n");

    const char *classNames[] = {
        "MatrixMacrosTests",
        "GLUtilsTests",
        "MatrixPrefsWindowTests",
        "MatrixViewTests",
        "MatrixTextureTests",
        "MatrixStripTests",
        "MetalAbstractionTests",
        "MetalRenderEngineTests",
        "MetalGlyphTextureTests",
        "MatrixMetalViewTests",
    };
    unsigned int numClasses = sizeof(classNames) / sizeof(classNames[0]);

    for (unsigned int i = 0; i < numClasses; i++) {
        Class cls = objc_getClass(classNames[i]);
        fprintf(stderr, "\n  Class lookup '%s': %s\n", classNames[i], cls ? "FOUND" : "NOT FOUND");
        fflush(stderr);
        if (!cls) {
            fprintf(stderr, "  Warning: class not found: %s\n", classNames[i]);
            continue;
        }
        fprintf(stderr, "  Found: %s\n", classNames[i]);
        runTestClass(cls, classNames[i]);
    }

    fprintf(stderr, "\n\n====== RedPill Results ======\n");
    fprintf(stderr, "Total: %lu  Passed: %lu  Errors: %lu\n",
          (unsigned long)g_total,
          (unsigned long)g_passed,
          (unsigned long)g_errors);
    if (g_failDetails.count > 0) {
        fprintf(stderr, "Errors:\n");
        for (NSString *d in g_failDetails) {
            fprintf(stderr, "  %s\n", [d UTF8String]);
        }
    }
    fprintf(stderr, "======\n");

    return (g_errors == 0) ? 0 : 1;
}
