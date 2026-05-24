#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/reboot.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/sysmacros.h>
#include <sys/types.h>
#include <unistd.h>

static int read_file(const char *path, char *buf, size_t size) {
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0)
        return -1;
    ssize_t n = read(fd, buf, size - 1);
    close(fd);
    if (n < 0)
        return -1;
    buf[n] = '\0';
    return 0;
}

static void strip_newline(char *s) {
    char *p = strchr(s, '\n');
    if (p)
        *p = '\0';
}

static int ensure_block_node(const char *name, char *dev, size_t dev_size) {
    char path[256];
    char majmin[64];
    snprintf(dev, dev_size, "/dev/%s", name);
    if (access(dev, F_OK) == 0)
        return 0;

    snprintf(path, sizeof(path), "/sys/class/block/%s/dev", name);
    if (read_file(path, majmin, sizeof(majmin)) < 0)
        return -1;
    strip_newline(majmin);

    char *colon = strchr(majmin, ':');
    if (!colon)
        return -1;
    *colon = '\0';
    unsigned int major = 0;
    unsigned int minor = 0;
    if (sscanf(majmin, "%u", &major) != 1 || sscanf(colon + 1, "%u", &minor) != 1)
        return -1;

    return mknod(dev, S_IFBLK | 0600, makedev(major, minor));
}

static int find_part_by_name(const char *partname, char *dev, size_t dev_size) {
    int dirfd = open("/sys/class/block", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (dirfd < 0)
        return -1;

    char buf[8192];
    for (;;) {
        int nread = syscall(SYS_getdents64, dirfd, buf, sizeof(buf));
        if (nread < 0) {
            close(dirfd);
            return -1;
        }
        if (nread == 0)
            break;
        for (int bpos = 0; bpos < nread;) {
            struct linux_dirent64 {
                unsigned long long d_ino;
                long long d_off;
                unsigned short d_reclen;
                unsigned char d_type;
                char d_name[];
            } *d = (struct linux_dirent64 *)(buf + bpos);
            const char *name = d->d_name;
            bpos += d->d_reclen;
            if (name[0] == '.')
                continue;

            char path[512];
            char uevent[4096];
            snprintf(path, sizeof(path), "/sys/class/block/%s/uevent", name);
            if (read_file(path, uevent, sizeof(uevent)) < 0)
                continue;

            const char *p = uevent;
            while (*p) {
                const char *line = p;
                const char *nl = strchr(p, '\n');
                size_t len = nl ? (size_t)(nl - line) : strlen(line);
                if (len > 9 && strncmp(line, "PARTNAME=", 9) == 0 && strlen(partname) == len - 9 && memcmp(line + 9, partname, len - 9) == 0) {
                    close(dirfd);
                    return ensure_block_node(name, dev, dev_size);
                }
                if (!nl)
                    break;
                p = nl + 1;
            }
        }
    }

    close(dirfd);
    return -1;
}

static int write_bcb(const char *command) {
    char misc[128];
    if (find_part_by_name("misc", misc, sizeof(misc)) < 0) {
        fprintf(stderr, "missing misc partition\n");
        return -1;
    }

    unsigned char msg[2048] = {0};
    size_t len = strlen(command);
    if (len >= sizeof(msg))
        len = sizeof(msg) - 1;
    memcpy(msg, command, len);

    int fd = open(misc, O_WRONLY | O_CLOEXEC);
    if (fd < 0) {
        perror(misc);
        return -1;
    }
    ssize_t done = 0;
    while (done < (ssize_t)sizeof(msg)) {
        ssize_t n = write(fd, msg + done, sizeof(msg) - done);
        if (n <= 0) {
            perror("write misc");
            close(fd);
            return -1;
        }
        done += n;
    }
    fsync(fd);
    close(fd);
    return 0;
}

static int restart2(const char *mode) {
    sync();
    if (mode && mode[0])
        return syscall(SYS_reboot, LINUX_REBOOT_MAGIC1, LINUX_REBOOT_MAGIC2, LINUX_REBOOT_CMD_RESTART2, mode);
    return syscall(SYS_reboot, LINUX_REBOOT_MAGIC1, LINUX_REBOOT_MAGIC2, LINUX_REBOOT_CMD_RESTART, NULL);
}

int main(int argc, char **argv) {
    if (argc != 2) {
        fprintf(stderr, "usage: %s recovery|fastbootd|bootloader|reboot\n", argv[0]);
        return 2;
    }

    const char *mode = argv[1];
    if (strcmp(mode, "recovery") == 0) {
        if (write_bcb("boot-recovery") < 0)
            return 1;
        restart2("recovery");
    } else if (strcmp(mode, "fastbootd") == 0) {
        if (write_bcb("boot-fastboot") < 0)
            return 1;
        restart2("recovery");
    } else if (strcmp(mode, "bootloader") == 0) {
        restart2("bootloader");
    } else if (strcmp(mode, "reboot") == 0) {
        restart2(NULL);
    } else {
        fprintf(stderr, "unknown mode: %s\n", mode);
        return 2;
    }

    perror("reboot");
    return errno ? errno : 1;
}
