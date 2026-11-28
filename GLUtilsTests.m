//
//  GLUtilsTests.m
//  RedPill Tests
//
//  Validates LogError behavior.
//
//  get_gl_error_name and CheckGLError are gone with the
//  GL removal, and their tests with them (13 -> 1).  The former CheckGLError
//  tests forced real GL errors through a headless NSOpenGLView context; that
//  whole environment is retired with the harness.  What remains is the
//  LogError rate-limit test: messages are captured via a dup2-to-tempfile
//  stderr redirect (NSLog output reaches redirected stderr).
//
//  Budget note: LogError's rate limit is PER CALL SITE (per distinct `func`
//  name): each site logs its first 4 messages, and sites can't exhaust each
//  other (2026-12-21 redesign — the old single process-wide counter let 4
//  unrelated early hiccups silence the rest of a days-long process).  The
//  tests below are order-independent: each uses func names unique to this
//  class, so each site starts with a fresh budget regardless of run order.
//

#import "GLUtilsTests.h"
#import "GLUtils.h"
#import <stdio.h>
#import <unistd.h>
#import <fcntl.h>

@implementation GLUtilsTests

#pragma mark - Helpers

// Runs `body` with stderr redirected to a temp file and returns whatever was
// written there.  stderr is restored even if body throws (assertion failure).
- (NSString *)stderrDuring:(void (^)(void))body {
    NSString *path = [NSTemporaryDirectory()
                      stringByAppendingPathComponent:@"rp2-glutils-capture.txt"];
    int saved = dup(STDERR_FILENO);
    int fd = open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (saved < 0 || fd < 0) {
        if (saved >= 0) close(saved);
        if (fd >= 0) close(fd);
        return nil;
    }
    dup2(fd, STDERR_FILENO);
    close(fd);
    @try {
        body();
    } @finally {
        // Give any asynchronous NSLog traffic a moment to land in the file.
        [NSThread sleepForTimeInterval:0.05];
        dup2(saved, STDERR_FILENO);
        close(saved);
    }
    NSString *captured = [NSString stringWithContentsOfFile:path
                                                   encoding:NSUTF8StringEncoding
                                                      error:nil];
    return captured ?: @"";
}

- (int)countLinesContaining:(NSString *)needle in:(NSString *)haystack {
    int n = 0;
    for (NSString *line in [haystack componentsSeparatedByString:@"\n"]) {
        if ([line rangeOfString:needle].location != NSNotFound) n++;
    }
    return n;
}

#pragma mark - LogError (stderr capture)

- (void)testLogErrorLogsAndRateLimits {
    // Same call site, 6 calls: the per-site budget logs exactly the first
    // four and silences the rest.
    NSString *captured = [self stderrDuring:^{
        for (int i = 1; i <= 6; i++) {
            LogError("rltest-same", "rltest-note");
        }
    }];
    XCTAssertNotNil(captured, @"stderr capture must succeed");

    XCTAssertEqual([self countLinesContaining:@"rltest-same" in:captured], 4,
                   @"LogError must log exactly the first 4 of 6 calls from one site");
    // The logged lines must carry the "%s: %s" format (site + note).
    XCTAssertTrue([captured rangeOfString:@"rltest-same: rltest-note"].location != NSNotFound,
                  @"logged lines must use the \"func: note\" format");
}

- (void)testLogErrorSitesAreIndependent {
    // Three DISTINCT call sites × 6 calls each: every site gets its own
    // budget of 4 — 12 logged total.  The old process-wide counter would
    // have logged only the first 4 of these 18 calls (site isolation is
    // the point of the redesign).
    NSString *captured = [self stderrDuring:^{
        const char *sites[3] = {"rltest-iso-a", "rltest-iso-b", "rltest-iso-c"};
        for (int s = 0; s < 3; s++) {
            for (int i = 1; i <= 6; i++) {
                LogError(sites[s], "rltest-note");
            }
        }
    }];
    XCTAssertNotNil(captured, @"stderr capture must succeed");

    XCTAssertEqual([self countLinesContaining:@"rltest-iso" in:captured], 12,
                   @"each of 3 sites must log its own first 4 (12 total)");
    for (int s = 0; s < 3; s++) {
        NSString *site = [NSString stringWithFormat:@"rltest-iso-%c", (char)('a' + s)];
        XCTAssertEqual([self countLinesContaining:site in:captured], 4,
                       @"site %@ must log exactly 4", site);
    }
}

@end