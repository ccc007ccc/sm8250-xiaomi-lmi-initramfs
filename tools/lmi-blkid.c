#define _GNU_SOURCE
#include <ctype.h>
#include <dirent.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

struct fsinfo {
    char label[257];
    char uuid[37];
    char type[16];
    char partlabel[257];
    char partuuid[80];
};

static void copy_trimmed(char *dst, size_t dst_size, const unsigned char *src, size_t src_size) {
    size_t n = src_size;
    while (n > 0 && (src[n - 1] == '\0' || isspace(src[n - 1])))
        n--;
    if (n >= dst_size)
        n = dst_size - 1;
    memcpy(dst, src, n);
    dst[n] = '\0';
}

static void copy_cstr(char *dst, size_t dst_size, const char *src) {
    size_t n = strlen(src);
    if (n >= dst_size)
        n = dst_size - 1;
    memcpy(dst, src, n);
    dst[n] = '\0';
}

static void uuid_string(const unsigned char *u, char out[37]) {
    snprintf(out, 37,
             "%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%02x%02x%02x%02x%02x%02x",
             u[0], u[1], u[2], u[3], u[4], u[5], u[6], u[7],
             u[8], u[9], u[10], u[11], u[12], u[13], u[14], u[15]);
}

static int read_exact_at(int fd, off_t off, void *buf, size_t len) {
    unsigned char *p = buf;
    size_t done = 0;
    while (done < len) {
        ssize_t n = pread(fd, p + done, len - done, off + done);
        if (n <= 0)
            return -1;
        done += (size_t)n;
    }
    return 0;
}

static const char *dev_name(const char *dev) {
    const char *slash = strrchr(dev, '/');
    return slash ? slash + 1 : dev;
}

static void read_part_info(const char *dev, struct fsinfo *info) {
    char path[512];
    snprintf(path, sizeof(path), "/sys/class/block/%s/uevent", dev_name(dev));
    FILE *f = fopen(path, "r");
    if (!f)
        return;

    char line[512];
    while (fgets(line, sizeof(line), f)) {
        char *nl = strchr(line, '\n');
        if (nl)
            *nl = '\0';
        if (strncmp(line, "PARTNAME=", 9) == 0) {
            copy_cstr(info->partlabel, sizeof(info->partlabel), line + 9);
        } else if (strncmp(line, "PARTUUID=", 9) == 0) {
            copy_cstr(info->partuuid, sizeof(info->partuuid), line + 9);
        }
    }
    fclose(f);
}

static int probe_fs(const char *dev, struct fsinfo *info) {
    memset(info, 0, sizeof(*info));
    read_part_info(dev, info);

    int fd = open(dev, O_RDONLY | O_CLOEXEC);
    if (fd < 0)
        return -1;

    unsigned char sb[1024];
    if (read_exact_at(fd, 1024, sb, sizeof(sb)) == 0 && sb[0x38] == 0x53 && sb[0x39] == 0xef) {
        snprintf(info->type, sizeof(info->type), "ext4");
        uuid_string(sb + 0x68, info->uuid);
        copy_trimmed(info->label, sizeof(info->label), sb + 0x78, 16);
        close(fd);
        return 0;
    }

    unsigned char xfs[512];
    if (read_exact_at(fd, 0, xfs, sizeof(xfs)) == 0 && memcmp(xfs, "XFSB", 4) == 0) {
        snprintf(info->type, sizeof(info->type), "xfs");
        uuid_string(xfs + 32, info->uuid);
        copy_trimmed(info->label, sizeof(info->label), xfs + 108, 12);
        close(fd);
        return 0;
    }

    unsigned char btrfs[4096];
    if (read_exact_at(fd, 65536, btrfs, sizeof(btrfs)) == 0 && memcmp(btrfs + 64, "_BHRfS_M", 8) == 0) {
        snprintf(info->type, sizeof(info->type), "btrfs");
        uuid_string(btrfs + 32, info->uuid);
        close(fd);
        return 0;
    }

    close(fd);
    return info->partlabel[0] || info->partuuid[0] ? 0 : -1;
}

static void print_blkid(const char *dev, const struct fsinfo *info) {
    printf("%s:", dev);
    if (info->label[0])
        printf(" LABEL=\"%s\"", info->label);
    if (info->uuid[0])
        printf(" UUID=\"%s\"", info->uuid);
    if (info->type[0])
        printf(" TYPE=\"%s\"", info->type);
    if (info->partlabel[0])
        printf(" PARTLABEL=\"%s\"", info->partlabel);
    if (info->partuuid[0])
        printf(" PARTUUID=\"%s\"", info->partuuid);
    printf("\n");
}

static bool match_spec(const struct fsinfo *info, const char *spec) {
    if (strncmp(spec, "LABEL=", 6) == 0)
        return strcmp(info->label, spec + 6) == 0;
    if (strncmp(spec, "UUID=", 5) == 0)
        return strcmp(info->uuid, spec + 5) == 0;
    if (strncmp(spec, "PARTLABEL=", 10) == 0)
        return strcmp(info->partlabel, spec + 10) == 0;
    if (strncmp(spec, "PARTUUID=", 9) == 0)
        return strcmp(info->partuuid, spec + 9) == 0;
    return false;
}

static bool is_partition_name(const char *name) {
    char path[512];
    snprintf(path, sizeof(path), "/sys/class/block/%s/partition", name);
    return access(path, R_OK) == 0;
}

static int findfs_main(int argc, char **argv) {
    if (argc < 2)
        return 2;
    const char *spec = argv[1];
    DIR *d = opendir("/sys/class/block");
    if (!d)
        return 1;

    struct dirent *de;
    while ((de = readdir(d))) {
        if (de->d_name[0] == '.')
            continue;
        if (!is_partition_name(de->d_name))
            continue;
        char dev[512];
        snprintf(dev, sizeof(dev), "/dev/%s", de->d_name);
        struct fsinfo info;
        if (probe_fs(dev, &info) == 0 && match_spec(&info, spec)) {
            puts(dev);
            closedir(d);
            return 0;
        }
    }

    closedir(d);
    return 1;
}

static int blkid_main(int argc, char **argv) {
    if (argc < 2)
        return 2;
    int rc = 0;
    for (int i = 1; i < argc; i++) {
        struct fsinfo info;
        if (probe_fs(argv[i], &info) == 0) {
            print_blkid(argv[i], &info);
        } else {
            rc = 2;
        }
    }
    return rc;
}

int main(int argc, char **argv) {
    const char *base = strrchr(argv[0], '/');
    base = base ? base + 1 : argv[0];
    if (strcmp(base, "findfs") == 0)
        return findfs_main(argc, argv);
    if (argc > 1 && strcmp(argv[1], "--findfs") == 0)
        return findfs_main(argc - 1, argv + 1);
    return blkid_main(argc, argv);
}
