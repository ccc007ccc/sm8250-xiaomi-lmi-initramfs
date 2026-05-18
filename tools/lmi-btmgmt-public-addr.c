#include <errno.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

#ifndef AF_BLUETOOTH
#define AF_BLUETOOTH 31
#endif

#ifndef PF_BLUETOOTH
#define PF_BLUETOOTH AF_BLUETOOTH
#endif

#ifndef BTPROTO_HCI
#define BTPROTO_HCI 1
#endif

#ifndef HCI_DEV_NONE
#define HCI_DEV_NONE 0xffff
#endif

#ifndef HCI_CHANNEL_CONTROL
#define HCI_CHANNEL_CONTROL 3
#endif

#define MGMT_OP_SET_PUBLIC_ADDRESS 0x0039
#define MGMT_EV_CMD_COMPLETE 0x0001
#define MGMT_EV_CMD_STATUS 0x0002
#define MGMT_TIMEOUT_MS 1500

struct sockaddr_hci {
	sa_family_t hci_family;
	unsigned short hci_dev;
	unsigned short hci_channel;
};

struct mgmt_hdr {
	uint16_t opcode;
	uint16_t index;
	uint16_t len;
} __attribute__((packed));

struct mgmt_cp_set_public_address {
	uint8_t bdaddr[6];
} __attribute__((packed));

static int hexval(char c)
{
	if (c >= '0' && c <= '9')
		return c - '0';
	if (c >= 'a' && c <= 'f')
		return c - 'a' + 10;
	if (c >= 'A' && c <= 'F')
		return c - 'A' + 10;
	return -1;
}

static int parse_addr(const char *text, uint8_t addr[6])
{
	char hex[12];
	int n = 0;

	for (const char *p = text; *p; p++) {
		if (*p == ':' || *p == '-' || *p == '\n' || *p == '\r')
			continue;
		if (hexval(*p) < 0)
			return -EINVAL;
		if (n >= 12)
			return -EINVAL;
		hex[n++] = *p;
	}

	if (n != 12)
		return -EINVAL;

	for (int i = 0; i < 6; i++) {
		int hi = hexval(hex[i * 2]);
		int lo = hexval(hex[i * 2 + 1]);

		if (hi < 0 || lo < 0)
			return -EINVAL;
		addr[i] = (uint8_t)((hi << 4) | lo);
	}

	return 0;
}

static int wait_for_status(int fd, uint16_t index)
{
	uint8_t buf[512];
	struct pollfd pfd = {
		.fd = fd,
		.events = POLLIN,
	};

	for (;;) {
		int ret = poll(&pfd, 1, MGMT_TIMEOUT_MS);

		if (ret < 0)
			return -errno;
		if (ret == 0)
			return -ETIMEDOUT;

		ssize_t len = read(fd, buf, sizeof(buf));
		if (len < 0)
			return -errno;
		if ((size_t)len < sizeof(struct mgmt_hdr))
			continue;

		struct mgmt_hdr *hdr = (struct mgmt_hdr *)buf;
		uint16_t event = hdr->opcode;
		uint16_t event_index = hdr->index;
		uint16_t event_len = hdr->len;
		uint8_t *data = buf + sizeof(*hdr);

		if ((size_t)len < sizeof(*hdr) + event_len)
			continue;
		if (event_index != index && event_index != HCI_DEV_NONE)
			continue;

		if (event == MGMT_EV_CMD_COMPLETE) {
			if (event_len < 3)
				continue;
			uint8_t status = data[0];
			uint16_t opcode = (uint16_t)data[1] | ((uint16_t)data[2] << 8);
			if (opcode != MGMT_OP_SET_PUBLIC_ADDRESS)
				continue;
			return status ? -status : 0;
		}

		if (event == MGMT_EV_CMD_STATUS) {
			if (event_len < 3)
				continue;
			uint8_t status = data[0];
			uint16_t opcode = (uint16_t)data[1] | ((uint16_t)data[2] << 8);
			if (opcode != MGMT_OP_SET_PUBLIC_ADDRESS)
				continue;
			return status ? -status : 0;
		}
	}
}

int main(int argc, char **argv)
{
	uint8_t display_addr[6];
	uint16_t index = 0;
	int fd;

	if (argc < 2 || argc > 3) {
		fprintf(stderr, "usage: %s XX:XX:XX:XX:XX:XX [hci-index]\n", argv[0]);
		return 2;
	}

	if (parse_addr(argv[1], display_addr) < 0) {
		fprintf(stderr, "invalid address: %s\n", argv[1]);
		return 2;
	}

	if (argc == 3)
		index = (uint16_t)strtoul(argv[2], NULL, 0);

	fd = socket(PF_BLUETOOTH, SOCK_RAW, BTPROTO_HCI);
	if (fd < 0) {
		perror("socket");
		return 1;
	}

	struct sockaddr_hci addr = {
		.hci_family = AF_BLUETOOTH,
		.hci_dev = HCI_DEV_NONE,
		.hci_channel = HCI_CHANNEL_CONTROL,
	};

	if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
		perror("bind");
		close(fd);
		return 1;
	}

	struct {
		struct mgmt_hdr hdr;
		struct mgmt_cp_set_public_address cp;
	} __attribute__((packed)) cmd = {
		.hdr = {
			.opcode = MGMT_OP_SET_PUBLIC_ADDRESS,
			.index = index,
			.len = sizeof(struct mgmt_cp_set_public_address),
		},
	};

	for (int i = 0; i < 6; i++)
		cmd.cp.bdaddr[i] = display_addr[5 - i];

	if (write(fd, &cmd, sizeof(cmd)) != sizeof(cmd)) {
		perror("write");
		close(fd);
		return 1;
	}

	int ret = wait_for_status(fd, index);
	close(fd);

	if (ret < 0) {
		fprintf(stderr, "set public address failed: %d\n", ret);
		return 1;
	}

	return 0;
}
