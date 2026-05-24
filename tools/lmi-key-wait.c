#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/input.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/select.h>
#include <time.h>
#include <unistd.h>

#ifndef KEY_VOLUMEDOWN
#define KEY_VOLUMEDOWN 114
#endif
#ifndef KEY_VOLUMEUP
#define KEY_VOLUMEUP 115
#endif
#ifndef KEY_POWER
#define KEY_POWER 116
#endif
#ifndef EV_KEY
#define EV_KEY 1
#endif
#ifndef EVIOCGRAB
#define EVIOCGRAB _IOW('E', 0x90, int)
#endif

static long long now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (long long)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static void drain_event_fd(int fd) {
    struct input_event ev;
    while (read(fd, &ev, sizeof(ev)) == sizeof(ev))
        ;
}

static int open_events(int *fds, int max_fds) {
    DIR *dir = opendir("/dev/input");
    struct dirent *de;
    int count = 0;

    if (!dir)
        return 0;

    while ((de = readdir(dir)) != NULL && count < max_fds) {
        char path[256];
        int fd;

        if (strncmp(de->d_name, "event", 5) != 0)
            continue;

        snprintf(path, sizeof(path), "/dev/input/%s", de->d_name);
        fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
        if (fd < 0)
            continue;
        ioctl(fd, EVIOCGRAB, 1);
        drain_event_fd(fd);
        fds[count++] = fd;
    }

    closedir(dir);
    return count;
}

static void close_events(int *fds, int count) {
    for (int i = 0; i < count; i++) {
        ioctl(fds[i], EVIOCGRAB, 0);
        close(fds[i]);
    }
}

static const char *key_name(unsigned short code) {
    switch (code) {
    case KEY_VOLUMEUP:
        return "up";
    case KEY_VOLUMEDOWN:
        return "down";
    case KEY_POWER:
        return "power";
    default:
        return NULL;
    }
}

int main(int argc, char **argv) {
    int timeout_ms = 1500;
    int fds[64];
    int count;
    int maxfd = -1;
    long long deadline = 0;

    if (argc > 1)
        timeout_ms = atoi(argv[1]);
    if (timeout_ms >= 0)
        deadline = now_ms() + timeout_ms;

    count = open_events(fds, 64);
    if (count <= 0) {
        if (timeout_ms < 0) {
            for (;;)
                sleep(60);
        }
        usleep((useconds_t)timeout_ms * 1000);
        puts("timeout");
        return 0;
    }

    for (int i = 0; i < count; i++) {
        if (fds[i] > maxfd)
            maxfd = fds[i];
    }

    for (;;) {
        fd_set rfds;
        struct timeval tv;
        struct timeval *tvp = NULL;
        int rc;

        FD_ZERO(&rfds);
        for (int i = 0; i < count; i++)
            FD_SET(fds[i], &rfds);

        if (timeout_ms >= 0) {
            long long remaining = deadline - now_ms();
            if (remaining <= 0) {
                close_events(fds, count);
                puts("timeout");
                return 0;
            }
            tv.tv_sec = remaining / 1000;
            tv.tv_usec = (remaining % 1000) * 1000;
            tvp = &tv;
        }

        rc = select(maxfd + 1, &rfds, NULL, NULL, tvp);
        if (rc < 0) {
            if (errno == EINTR)
                continue;
            close_events(fds, count);
            puts("timeout");
            return 0;
        }
        if (rc == 0) {
            close_events(fds, count);
            puts("timeout");
            return 0;
        }

        for (int i = 0; i < count; i++) {
            if (!FD_ISSET(fds[i], &rfds))
                continue;

            for (;;) {
                struct input_event ev;
                ssize_t n = read(fds[i], &ev, sizeof(ev));
                const char *name;

                if (n < 0) {
                    if (errno == EAGAIN || errno == EWOULDBLOCK)
                        break;
                    break;
                }
                if (n != sizeof(ev))
                    break;
                if (ev.type != EV_KEY || ev.value == 0)
                    continue;

                name = key_name(ev.code);
                if (!name)
                    continue;

                close_events(fds, count);
                puts(name);
                return 0;
            }
        }
    }
}
