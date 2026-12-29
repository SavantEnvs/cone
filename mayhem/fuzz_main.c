// mayhem/fuzz_main.c — the fuzz binary's entry point: `conec-fuzz <cone|conebuild> <input-file>`.
//
// conec picks what it does from its source path's extension (.cone: a program, .conebuild: a build
// description, anything else: an immediate "unknown extension" error after ~2.1k edges of start-up). AFL
// harnesses stage their input under a name of their own, with no extension, so the input is copied to a
// private temporary path with the extension the target wants, and conec's real main (in this process, renamed
// conec_main by build.sh, nothing else in conec.c is touched) is run on that as `conec --check <path>`.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int conec_main(int argc, char **argv);

static char tmppath[256];

static void cleanup(void) { unlink(tmppath); }

// ASan calls this before it aborts on an error, which skips atexit
void __asan_on_error(void) { cleanup(); }

int main(int argc, char **argv) {
    if (argc != 3 || (strcmp(argv[1], "cone") != 0 && strcmp(argv[1], "conebuild") != 0)) {
        fprintf(stderr, "usage: %s <cone|conebuild> <input-file>\n", argv[0]);
        return 2;
    }
    FILE *in = fopen(argv[2], "rb");
    if (!in) {
        perror(argv[2]);
        return 2;
    }
    // The fuzzing phase may run with a read-only or missing /tmp: try each writable directory in turn
    char inpath[4096];
    snprintf(inpath, sizeof(inpath), "%s", argv[2]);
    char *slash = strrchr(inpath, '/');
    if (slash) *slash = 0;
    const char *dirs[] = {getenv("TMPDIR"), "/tmp", "/dev/shm", "/var/tmp", ".", slash ? inpath : NULL};
    FILE *out = NULL;
    for (size_t i = 0; i < sizeof(dirs) / sizeof(dirs[0]) && !out; i++) {
        if (!dirs[i] || !*dirs[i]) continue;
        // mkstemps: a unique name even when parallel workers share the directory and pids repeat
        snprintf(tmppath, sizeof(tmppath), "%s/conec-fuzz-XXXXXX.%s", dirs[i], argv[1]);
        int fd = mkstemps(tmppath, (int)strlen(argv[1]) + 1);
        if (fd >= 0 && !(out = fdopen(fd, "wb"))) close(fd);
    }
    if (!out) {
        fprintf(stderr, "%s: no writable directory for the temporary source file\n", argv[0]);
        return 2;
    }
    char buf[65536];
    size_t n;
    while ((n = fread(buf, 1, sizeof(buf), in)) > 0)
        fwrite(buf, 1, n, out);
    fclose(in);
    fclose(out);
    char *cargv[] = {argv[0], (char *)"--check", tmppath, NULL};
    // conec runs in this process (AFL's coverage map is this process's), so the exit() it calls on an error
    // ends it through the atexit hook, and an ASan abort through __asan_on_error: both remove the file
    atexit(cleanup);
    return conec_main(3, cargv);
}
