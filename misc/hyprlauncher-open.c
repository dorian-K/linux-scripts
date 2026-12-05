/*
 * hyprlauncher-open: open (or toggle/close) an already running hyprlauncher
 * daemon without starting the full hyprlauncher binary.
 *
 * `hyprlauncher` as a client maps ~120 shared libraries (toolkit, GL, ICU,
 * curl, qalculate, ...) just to send ~60 bytes over the daemon's socket, which
 * took ~50ms per Super+R. This replays the same hyprwire exchange, captured
 * with strace from hyprlauncher's own client, and checks every reply. If
 * anything differs (daemon not running, protocol changed after an update), it
 * execs the real `hyprlauncher`, so the worst case is the old speed.
 *
 * Build: cc -O2 -o ~/.local/bin/hyprlauncher-open misc/hyprlauncher-open.c
 * Usage: hyprlauncher-open [open|toggle|close]
 */

#include <errno.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

#define REPLY_TIMEOUT_MS 1000

static int send_all(int fd, const unsigned char *buf, size_t len) {
    while (len > 0) {
        ssize_t n = send(fd, buf, len, MSG_NOSIGNAL);
        if (n < 0) {
            if (errno == EINTR)
                continue;
            return -1;
        }
        buf += n;
        len -= (size_t)n;
    }
    return 0;
}

/* Read exactly `len` bytes and require them to equal `want`. */
static int expect(int fd, const unsigned char *want, size_t len) {
    unsigned char got[64];
    size_t have = 0;

    if (len > sizeof(got))
        return -1;

    while (have < len) {
        struct pollfd pfd = {.fd = fd, .events = POLLIN};
        int r = poll(&pfd, 1, REPLY_TIMEOUT_MS);
        if (r < 0 && errno == EINTR)
            continue;
        if (r <= 0)
            return -1;
        ssize_t n = recv(fd, got + have, len - have, 0);
        if (n <= 0)
            return -1;
        have += (size_t)n;
    }
    return memcmp(got, want, len) == 0 ? 0 : -1;
}

/* Same path as hyprlauncher's socketPathForDisplay(): FNV-1a of WAYLAND_DISPLAY. */
static int socket_path(char *out, size_t size) {
    const char *runtime = getenv("XDG_RUNTIME_DIR");
    const char *display = getenv("WAYLAND_DISPLAY");
    if (!runtime || !*runtime)
        return -1;
    if (!display)
        display = "";

    uint64_t hash = 14695981039346656037ULL;
    for (const unsigned char *c = (const unsigned char *)display; *c; c++) {
        hash ^= *c;
        hash *= 1099511628211ULL;
    }

    int n = snprintf(out, size, "%s/.hyprlauncher-%016llx.sock", runtime, (unsigned long long)hash);
    return n > 0 && (size_t)n < size ? 0 : -1;
}

#define MSG(...) ((const unsigned char[]){__VA_ARGS__}), sizeof((const unsigned char[]){__VA_ARGS__})

static int talk(unsigned char state) {
    struct sockaddr_un addr = {.sun_family = AF_UNIX};
    if (socket_path(addr.sun_path, sizeof(addr.sun_path)) < 0)
        return -1;

    int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0)
        return -1;

    int ok = connect(fd, (struct sockaddr *)&addr, sizeof(addr)) == 0
        /* handshake */
        && send_all(fd, MSG(0x01, ' ', 0x03, 'V', 'A', 'X', 0x00)) == 0
        && expect(fd, MSG(0x02, '!', 0x10, 0x01, 0x01, 0x00, 0x00, 0x00, 0x00)) == 0
        && send_all(fd, MSG(0x03, 0x10, 0x01, 0x00, 0x00, 0x00, 0x00)) == 0
        && expect(fd, MSG(0x04, '!', ' ', 0x01, 0x13,
                          'h', 'y', 'p', 'r', 'l', 'a', 'u', 'n', 'c', 'h', 'e', 'r', '_', 'c', 'o', 'r', 'e', '@', '1',
                          0x00)) == 0
        /* bind hyprlauncher_core */
        && send_all(fd, MSG(0x0a, 0x10, 0x01, 0x00, 0x00, 0x00, ' ', 0x11,
                            'h', 'y', 'p', 'r', 'l', 'a', 'u', 'n', 'c', 'h', 'e', 'r', '_', 'c', 'o', 'r', 'e',
                            0x10, 0x01, 0x00, 0x00, 0x00, 0x00)) == 0
        && expect(fd, MSG(0x0b, 0x10, 0x01, 0x00, 0x00, 0x00, 0x10, 0x01, 0x00, 0x00, 0x00, 0x00)) == 0
        /* select_finder(""), as the stock client sends before opening */
        && send_all(fd, MSG('d', '"', 0x01, 0x00, 0x00, 0x00, 0x10, 0x02, 0x00, 0x00, 0x00, ' ', 0x00, 0x00)) == 0
        /* set_open_state(state) */
        && send_all(fd, MSG('d', '"', 0x01, 0x00, 0x00, 0x00, 0x10, 0x00, 0x00, 0x00, 0x00, 0x10, state, 0x00, 0x00,
                            0x00, 0x00)) == 0
        /* trailing call the stock client sends before it exits */
        && send_all(fd, MSG('d', '"', 0x01, 0x00, 0x00, 0x00, 0x10, 0x04, 0x00, 0x00, 0x00, 0x00)) == 0;

    close(fd);
    return ok ? 0 : -1;
}

int main(int argc, char **argv) {
    const char *mode = argc > 1 ? argv[1] : "open";
    unsigned char state;

    if (strcmp(mode, "open") == 0)
        state = 1;
    else if (strcmp(mode, "toggle") == 0)
        state = 0;
    else if (strcmp(mode, "close") == 0)
        state = 2;
    else {
        fprintf(stderr, "usage: %s [open|toggle|close]\n", argv[0]);
        return 2;
    }

    if (talk(state) == 0)
        return 0;

    /* Fall back to the real client. It has no "close" flag, and opening
       instead would be wrong, so a failed close just fails. */
    if (state == 2)
        return 1;
    if (state == 0)
        execlp("hyprlauncher", "hyprlauncher", "--toggle", (char *)NULL);
    else
        execlp("hyprlauncher", "hyprlauncher", (char *)NULL);
    perror("hyprlauncher-open: exec hyprlauncher");
    return 1;
}
