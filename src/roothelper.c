// Minimal root helper. Spawned by launchd via RemoteCall posix_spawn.
// argv: Tsush1maHelper <outPath> <cmd>
#include <stdio.h>
#include <unistd.h>
#include <sys/stat.h>
#include <errno.h>

int tsush_helper_entry(int argc, char **argv) {
    const char *outPath = argc > 1 ? argv[1] : NULL;
    const char *cmd = argc > 2 ? argv[2] : "";
    FILE *f = outPath ? fopen(outPath, "w") : NULL;
    if (!f) return 2;

    fprintf(f, "helper uid=%d euid=%d gid=%d egid=%d pid=%d cmd=%s\n",
            getuid(), geteuid(), getgid(), getegid(), getpid(), cmd);

    errno = 0;
    int mkr = mkdir("/var/jb", 0755);
    int mkerr = errno;
    fprintf(f, "mkdir /var/jb ret=%d errno=%d\n", mkr, mkerr);

    const char *tp = "/var/tsush1ma_root_test.txt";
    errno = 0;
    FILE *tf = fopen(tp, "w");
    int terr = errno;
    if (tf) {
        fprintf(tf, "root test ok uid=%d euid=%d pid=%d\n", getuid(), geteuid(), getpid());
        fflush(tf);
        fsync(fileno(tf));
        fclose(tf);
        fprintf(f, "write %s ok\n", tp);
        struct stat st;
        if (stat(tp, &st) == 0) {
            fprintf(f, "stat uid=%d gid=%d size=%lld mode=0%o\n",
                    st.st_uid, st.st_gid, (long long)st.st_size, st.st_mode & 07777);
        }
    } else {
        fprintf(f, "write %s failed errno=%d\n", tp, terr);
    }

    fflush(f);
    fsync(fileno(f));
    fclose(f);
    return 0;
}

#ifndef TSUSH1MA_IN_APP
int main(int argc, char **argv) { return tsush_helper_entry(argc, argv); }
#endif
