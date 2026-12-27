/*
 * noterm.so - LD_PRELOAD shim that keeps a process from handling the stop
 * signals (TERM, HUP, INT, QUIT): any handler it installs for them is replaced
 * with SIG_IGN.
 *
 * For wineserver: it unblocks and catches SIGTERM and shuts down at once, and
 * every Wine process (the game included) dies with it. A container stop sends
 * TERM to every process, so a Windows server could not save on stop through
 * its own console (Return to Moria types "exit"). Start the wineserver with
 *   LD_PRELOAD=/usr/lib/bipops/noterm.so wineserver -p
 * and end it with "wineserver -k" after the save.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <signal.h>
#include <stddef.h>

static int stop_signal(int sig)
{
    return sig == SIGTERM || sig == SIGHUP || sig == SIGINT || sig == SIGQUIT;
}

int sigaction(int sig, const struct sigaction *act, struct sigaction *old)
{
    static int (*real)(int, const struct sigaction *, struct sigaction *);
    if (!real)
        real = (int (*)(int, const struct sigaction *, struct sigaction *))dlsym(RTLD_NEXT, "sigaction");
    if (act && stop_signal(sig)) {
        struct sigaction ign = *act;
        ign.sa_handler = SIG_IGN;
        ign.sa_flags &= ~SA_SIGINFO;
        return real(sig, &ign, old);
    }
    return real(sig, act, old);
}

sighandler_t signal(int sig, sighandler_t handler)
{
    static sighandler_t (*real)(int, sighandler_t);
    if (!real)
        real = (sighandler_t (*)(int, sighandler_t))dlsym(RTLD_NEXT, "signal");
    return real(sig, stop_signal(sig) ? SIG_IGN : handler);
}
