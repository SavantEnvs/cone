// The code-generation entry points conec's main() calls, for a build that stops after analysis.
//
// The Cone front end (lexer, parser, name resolution, type check, flow analysis) is plain C; only
// compiler/c/genllvm/ needs LLVM 23.1, which this image does not have. The conec the fuzz target
// builds is upstream's own conec.c, unmodified, linked with these in place of genllvm/: it runs
// every phase up to and including doAnalysis, and `--check` ends there on a program with no errors.
// genSetup does what upstream's does to the options before analysis reads them, minus the LLVM
// target-machine query (the host is 64-bit).
#include "conec.h"
#include "coneopts.h"
#include "genllvm/genllvm.h"

#include <string.h>

void genSetup(GenState *gen, ConeOptions *opt) {
    memset(gen, 0, sizeof(*gen));
    gen->opt = opt;
    // What genlCreateMachine fills in: the host triple (LLVM's default for this Debian: x86_64-pc-linux-gnu)
    // decides which platform-conditional declarations the front end reads (parser/parsemeta.c).
    if (!opt->triple)
        opt->triple = "x86_64-pc-linux-gnu";
    if (!opt->cpu)
        opt->cpu = "generic";
    if (!opt->features)
        opt->features = "";
    opt->gpu = opt->triple != NULL && strncmp(opt->triple, "spirv", 5) == 0;
    opt->vulkan = opt->gpu && strstr(opt->triple, "vulkan") != NULL;
    opt->lto = opt->lto && opt->release && !opt->gpu && !opt->wasm;
    opt->debuginfo = !opt->strip_debug && (!opt->release || !(opt->wasm || opt->gpu));
    opt->ptrsize = opt->vulkan ? 32 : 64;
}

void genClose(GenState *gen) { (void)gen; }
void genpgm(GenState *gen, ProgramNode *pgm) { (void)gen; (void)pgm; }
int genlLtoLink(ConeOptions *opt, int nfiles, char **files) { (void)opt; (void)nfiles; (void)files; return 0; }
int genlGpuIsMathSymbol(const char *symbol, unsigned nargs) { (void)symbol; (void)nargs; return 0; }
