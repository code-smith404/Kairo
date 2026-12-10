/* kairo-layer-test-client — minimal wlr-layer-shell client for the smoke test.
 *
 * Maps one layer surface anchored to an edge with an exclusive zone, prints
 * the size the compositor configures it to, and lives for a bounded time.
 * This is how the compositor's layer-shell path is verified end to end.
 *
 * Usage: layer-client <top|bottom> <exclusive-zone> <seconds>
 */
#define _DEFAULT_SOURCE 1

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <unistd.h>
#include <sys/mman.h>
#include <wayland-client.h>
#include "wlr-layer-shell-unstable-v1-client-protocol.h"

static struct wl_compositor *compositor;
static struct wl_shm *shm;
static struct wl_output *output;
static struct zwlr_layer_shell_v1 *layer_shell;
static struct wl_surface *surface;
static struct zwlr_layer_surface_v1 *layer_surface;
static struct wl_buffer *buffer;
static int got_configure;
static int configured_width = -1;
static int configured_height = -1;
static uint32_t anchor;
static int32_t exclusive;

static void shm_format(void *data, struct wl_shm *s, uint32_t format) {
	(void)data; (void)s; (void)format;
}

static const struct wl_shm_listener shm_listener = { .format = shm_format };

static void registry_global(void *data, struct wl_registry *registry, uint32_t name,
		const char *interface, uint32_t version) {
	(void)data;
	if (strcmp(interface, wl_compositor_interface.name) == 0) {
		compositor = wl_registry_bind(registry, name, &wl_compositor_interface, 4);
	} else if (strcmp(interface, wl_shm_interface.name) == 0) {
		shm = wl_registry_bind(registry, name, &wl_shm_interface, 1);
		wl_shm_add_listener(shm, &shm_listener, NULL);
	} else if (strcmp(interface, wl_output_interface.name) == 0 && output == NULL) {
		output = wl_registry_bind(registry, name, &wl_output_interface, 1);
	} else if (strcmp(interface, zwlr_layer_shell_v1_interface.name) == 0) {
		layer_shell = wl_registry_bind(registry, name, &zwlr_layer_shell_v1_interface,
				version < 3 ? version : 3);
	}
}

static void registry_remove(void *data, struct wl_registry *registry, uint32_t name) {
	(void)data; (void)registry; (void)name;
}

static const struct wl_registry_listener registry_listener = {
	.global = registry_global,
	.global_remove = registry_remove,
};

static struct wl_buffer *make_buffer(int width, int height) {
	const int stride = width * 4;
	const int size = stride * height;
	char path[] = "/tmp/kairo-layer-test-shm-XXXXXX";
	int fd = mkstemp(path);
	if (fd < 0) {
		return NULL;
	}
	unlink(path);
	if (ftruncate(fd, size) < 0) {
		close(fd);
		return NULL;
	}
	uint32_t *pixels = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
	if (pixels == MAP_FAILED) {
		close(fd);
		return NULL;
	}
	for (int i = 0; i < width * height; i++) {
		pixels[i] = 0xff6ea53a;
	}
	munmap(pixels, size);

	struct wl_shm_pool *pool = wl_shm_create_pool(shm, fd, size);
	struct wl_buffer *buf = wl_shm_pool_create_buffer(pool, 0, width, height, stride,
			WL_SHM_FORMAT_XRGB8888);
	wl_shm_pool_destroy(pool);
	close(fd);
	return buf;
}

static void layer_configure(void *data, struct zwlr_layer_surface_v1 *s,
		uint32_t serial, uint32_t width, uint32_t height) {
	(void)data;
	zwlr_layer_surface_v1_ack_configure(s, serial);
	configured_width = (int)width;
	configured_height = (int)height;
	printf("layer configure %ux%u\n", width, height);
	fflush(stdout);
	if (buffer == NULL) {
		/* Honour the configured size; a zero means the compositor left the
		 * choice to us, and then the client's desired size applies. */
		int w = width > 0 ? (int)width : 400;
		int h = height > 0 ? (int)height : 40;
		buffer = make_buffer(w, h);
		if (buffer != NULL) {
			wl_surface_attach(surface, buffer, 0, 0);
			wl_surface_damage_buffer(surface, 0, 0, w, h);
		} else {
			printf("buffer creation failed: %s\n", strerror(errno));
		}
	}
	got_configure = 1;
	wl_surface_commit(surface);
}

static void layer_closed(void *data, struct zwlr_layer_surface_v1 *s) {
	(void)data; (void)s;
	printf("layer closed\n");
	fflush(stdout);
}

static const struct zwlr_layer_surface_v1_listener layer_surface_listener = {
	.configure = layer_configure,
	.closed = layer_closed,
};

int main(int argc, char **argv) {
	if (argc < 4) {
		fprintf(stderr, "usage: layer-client <top|bottom> <exclusive> <seconds>\n");
		return 2;
	}
	if (strcmp(argv[1], "top") == 0) {
		anchor = ZWLR_LAYER_SURFACE_V1_ANCHOR_TOP | ZWLR_LAYER_SURFACE_V1_ANCHOR_LEFT |
				ZWLR_LAYER_SURFACE_V1_ANCHOR_RIGHT;
	} else {
		anchor = ZWLR_LAYER_SURFACE_V1_ANCHOR_BOTTOM | ZWLR_LAYER_SURFACE_V1_ANCHOR_LEFT |
				ZWLR_LAYER_SURFACE_V1_ANCHOR_RIGHT;
	}
	exclusive = (int32_t)atoi(argv[2]);
	const int seconds = atoi(argv[3]);

	struct wl_display *display = wl_display_connect(NULL);
	if (display == NULL) {
		fprintf(stderr, "cannot connect to the compositor\n");
		return 1;
	}

	struct wl_registry *registry = wl_display_get_registry(display);
	wl_registry_add_listener(registry, &registry_listener, NULL);
	wl_display_roundtrip(display);

	if (compositor == NULL || shm == NULL || layer_shell == NULL) {
		fprintf(stderr, "missing required globals (compositor=%p shm=%p layer_shell=%p)\n",
				(void *)compositor, (void *)shm, (void *)layer_shell);
		return 1;
	}

	surface = wl_compositor_create_surface(compositor);
	layer_surface = zwlr_layer_shell_v1_get_layer_surface(layer_shell, surface, output,
			ZWLR_LAYER_SHELL_V1_LAYER_BOTTOM, "kairo-test");
	zwlr_layer_surface_v1_add_listener(layer_surface, &layer_surface_listener, NULL);
	zwlr_layer_surface_v1_set_anchor(layer_surface, anchor);
	zwlr_layer_surface_v1_set_exclusive_zone(layer_surface, exclusive);
	zwlr_layer_surface_v1_set_size(layer_surface, 0, 40);
	wl_surface_commit(surface);

	for (int i = 0; i < seconds * 20; i++) {
		if (wl_display_dispatch(display) < 0) {
			break;
		}
		usleep(50000);
	}

	printf("configured=%d %s\n", got_configure, got_configure ? "ok" : "missing");
	fflush(stdout);

	if (buffer != NULL) {
		wl_buffer_destroy(buffer);
	}
	zwlr_layer_surface_v1_destroy(layer_surface);
	wl_surface_destroy(surface);
	wl_display_disconnect(display);
	return got_configure ? 0 : 1;
}
