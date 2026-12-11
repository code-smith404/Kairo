/* kairo-test-client — minimal xdg-shell client used by the headless smoke test.
 *
 * It maps one toplevel, prints the size the compositor configures it to, and
 * exits. This is how the compositor's tiling path is verified end to end.
 */
#define _DEFAULT_SOURCE 1

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <unistd.h>
#include <sys/mman.h>
#include <wayland-client.h>
#include "xdg-shell-client-protocol.h"

static struct wl_compositor *compositor;
static struct wl_shm *shm;
static struct xdg_wm_base *wm_base;
static struct wl_surface *surface;
static struct xdg_surface *xdg_surface;
static struct xdg_toplevel *toplevel;
static struct wl_buffer *buffer;
static struct wl_surface *popup_surface;
static struct xdg_surface *popup_xdg;
static struct xdg_popup *popup;
static struct wl_buffer *popup_buffer;
static int popup_configured;
static int configured_width;
static int configured_height;
static int got_configure;
static int want_popup;
static int want_redraw;
static int redraw_done;

static void shm_format(void *data, struct wl_shm *s, uint32_t format) {
	(void)data; (void)s; (void)format;
}

static const struct wl_shm_listener shm_listener = { .format = shm_format };

static void wm_base_ping(void *data, struct xdg_wm_base *base, uint32_t serial) {
	(void)data;
	xdg_wm_base_pong(base, serial);
}

static const struct xdg_wm_base_listener wm_base_listener = { .ping = wm_base_ping };

static void registry_global(void *data, struct wl_registry *registry, uint32_t name,
		const char *interface, uint32_t version) {
	(void)data; (void)version;
	if (strcmp(interface, wl_compositor_interface.name) == 0) {
		compositor = wl_registry_bind(registry, name, &wl_compositor_interface, 4);
	} else if (strcmp(interface, wl_shm_interface.name) == 0) {
		shm = wl_registry_bind(registry, name, &wl_shm_interface, 1);
		wl_shm_add_listener(shm, &shm_listener, NULL);
	} else if (strcmp(interface, xdg_wm_base_interface.name) == 0) {
		wm_base = wl_registry_bind(registry, name, &xdg_wm_base_interface, 1);
		xdg_wm_base_add_listener(wm_base, &wm_base_listener, NULL);
	}
}

static void registry_remove(void *data, struct wl_registry *registry, uint32_t name) {
	(void)data; (void)registry; (void)name;
}

static const struct wl_registry_listener registry_listener = {
	.global = registry_global,
	.global_remove = registry_remove,
};

static struct wl_buffer *make_buffer_with(int width, int height, uint32_t colour) {
	const int stride = width * 4;
	const int size = stride * height;
	char path[] = "/tmp/kairo-test-shm-XXXXXX";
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
		pixels[i] = colour;
	}
	munmap(pixels, size);

	struct wl_shm_pool *pool = wl_shm_create_pool(shm, fd, size);
	struct wl_buffer *buf = wl_shm_pool_create_buffer(pool, 0, width, height, stride,
			WL_SHM_FORMAT_XRGB8888);
	wl_shm_pool_destroy(pool);
	close(fd);
	return buf;
}

static struct wl_buffer *make_buffer(int width, int height) {
	return make_buffer_with(width, height, 0xff3a6ea5);
}

static void popup_surface_configure(void *data, struct xdg_surface *s, uint32_t serial) {
	(void)data;
	xdg_surface_ack_configure(s, serial);
	if (popup_buffer == NULL) {
		popup_buffer = make_buffer(180, 120);
		if (popup_buffer != NULL) {
			wl_surface_attach(popup_surface, popup_buffer, 0, 0);
			wl_surface_damage_buffer(popup_surface, 0, 0, 180, 120);
		}
	}
	popup_configured = popup_buffer != NULL;
	printf("popup configured %dx%d\n", 180, 120);
	fflush(stdout);
	wl_surface_commit(popup_surface);
}

static const struct xdg_surface_listener popup_surface_listener = {
	.configure = popup_surface_configure,
};

static void popup_configure(void *data, struct xdg_popup *p, int32_t x, int32_t y,
		int32_t width, int32_t height) {
	(void)data; (void)p;
	printf("popup position %dx%d at %d,%d\n", width, height, x, y);
	fflush(stdout);
}

static void popup_done(void *data, struct xdg_popup *p) {
	(void)data; (void)p;
	printf("popup done\n");
	fflush(stdout);
}

static const struct xdg_popup_listener popup_listener = {
	.configure = popup_configure,
	.popup_done = popup_done,
};

/* Opens a menu-sized popup anchored inside the toplevel. This is what a
 * toolkit does when a menu button is pressed, minus the toolkit. */
static void open_popup(void) {
	popup_surface = wl_compositor_create_surface(compositor);
	popup_xdg = xdg_wm_base_get_xdg_surface(wm_base, popup_surface);
	xdg_surface_add_listener(popup_xdg, &popup_surface_listener, NULL);

	struct xdg_positioner *positioner = xdg_wm_base_create_positioner(wm_base);
	xdg_positioner_set_size(positioner, 180, 120);
	xdg_positioner_set_anchor_rect(positioner, 40, 40, 1, 1);
	xdg_positioner_set_anchor(positioner, XDG_POSITIONER_ANCHOR_BOTTOM_RIGHT);
	xdg_positioner_set_gravity(positioner, XDG_POSITIONER_GRAVITY_BOTTOM_RIGHT);
	popup = xdg_surface_get_popup(popup_xdg, xdg_surface, positioner);
	xdg_popup_add_listener(popup, &popup_listener, NULL);
	xdg_positioner_destroy(positioner);
	wl_surface_commit(popup_surface);
}

/* Redraws in place: same size, new colour, no configure, no resize. This is
 * what a text editor does when you type, and exactly what a compositor that
 * only repaints on its own events would miss. The smoke test uses it to prove
 * the damage path, printing "redrawn" once the new buffer is committed. */
static void redraw_now(uint32_t colour) {
	if (buffer != NULL) {
		wl_buffer_destroy(buffer);
		buffer = NULL;
	}
	int w = configured_width > 0 ? configured_width : 400;
	int h = configured_height > 0 ? configured_height : 300;
	buffer = make_buffer_with(w, h, colour);
	if (buffer == NULL) {
		printf("redraw buffer failed: %s\n", strerror(errno));
		fflush(stdout);
		return;
	}
	wl_surface_attach(surface, buffer, 0, 0);
	wl_surface_damage_buffer(surface, 0, 0, w, h);
	wl_surface_commit(surface);
	printf("redrawn attached %dx%d\n", w, h);
	fflush(stdout);
}

static void xdg_surface_configure(void *data, struct xdg_surface *s, uint32_t serial) {
	(void)data;
	xdg_surface_ack_configure(s, serial);
	if (buffer == NULL) {
		/* A 0x0 configure means "no preference"; a real toolkit picks its
		 * own default here, and so do we, otherwise no buffer is ever
		 * attached and the surface never maps. */
		int w = configured_width > 0 ? configured_width : 400;
		int h = configured_height > 0 ? configured_height : 300;
		buffer = make_buffer(w, h);
		if (buffer != NULL) {
			printf("attached buffer %dx%d\n", w, h);
			fflush(stdout);
			wl_surface_attach(surface, buffer, 0, 0);
			wl_surface_damage_buffer(surface, 0, 0, w, h);
		} else {
			printf("buffer creation failed: %s\n", strerror(errno));
			fflush(stdout);
		}
	}
	if (want_popup && popup == NULL) {
		open_popup();
	}
	got_configure = 1;
	wl_surface_commit(surface);
}

static const struct xdg_surface_listener xdg_surface_listener = {
	.configure = xdg_surface_configure,
};

static void toplevel_configure(void *data, struct xdg_toplevel *t, int32_t width,
		int32_t height, struct wl_array *states) {
	(void)data; (void)t; (void)states;
	configured_width = width;
	configured_height = height;
	printf("toplevel configure %dx%d\n", width, height);
	fflush(stdout);
}

static void toplevel_close(void *data, struct xdg_toplevel *t) {
	(void)data; (void)t;
	printf("toplevel close\n");
	fflush(stdout);
}

// wm_capabilities and configure_bounds were added in wayland-protocols 1.31.
// Distributions with an older xdg-shell (Ubuntu 22.04 ships 1.25) generate a
// listener without those members, so only reference them when present. The
// test asserts tiling geometry, which neither event affects.
#ifdef XDG_TOPLEVEL_CONFIGURE_BOUNDS_SINCE_VERSION
static void toplevel_bounds(void *data, struct xdg_toplevel *t, int32_t w, int32_t h) {
	(void)data; (void)t; (void)w; (void)h;
}
#endif

#ifdef XDG_TOPLEVEL_WM_CAPABILITIES_SINCE_VERSION
static void toplevel_capabilities(void *data, struct xdg_toplevel *t, struct wl_array *caps) {
	(void)data; (void)t; (void)caps;
}
#endif

static const struct xdg_toplevel_listener toplevel_listener = {
	.configure = toplevel_configure,
	.close = toplevel_close,
#ifdef XDG_TOPLEVEL_CONFIGURE_BOUNDS_SINCE_VERSION
	.configure_bounds = toplevel_bounds,
#endif
#ifdef XDG_TOPLEVEL_WM_CAPABILITIES_SINCE_VERSION
	.wm_capabilities = toplevel_capabilities,
#endif
};

int main(int argc, char **argv) {
	want_popup = argc > 1 && strcmp(argv[1], "popup") == 0;
	want_redraw = argc > 1 && strcmp(argv[1], "redraw") == 0;
	const char *app_id = (want_popup || want_redraw) ? (want_redraw ? "redraw" : "menu") : (argc > 1 ? argv[1] : "kairo-test");
	const char *title = argc > 3 ? argv[3] : app_id;
	const int seconds = argc > 2 ? atoi(argv[2]) : 2;

	struct wl_display *display = wl_display_connect(NULL);
	if (display == NULL) {
		fprintf(stderr, "cannot connect to the compositor\n");
		return 1;
	}

	struct wl_registry *registry = wl_display_get_registry(display);
	wl_registry_add_listener(registry, &registry_listener, NULL);
	wl_display_roundtrip(display);

	if (compositor == NULL || shm == NULL || wm_base == NULL) {
		fprintf(stderr, "missing required globals\n");
		return 1;
	}

	surface = wl_compositor_create_surface(compositor);
	xdg_surface = xdg_wm_base_get_xdg_surface(wm_base, surface);
	xdg_surface_add_listener(xdg_surface, &xdg_surface_listener, NULL);
	toplevel = xdg_surface_get_toplevel(xdg_surface);
	xdg_toplevel_add_listener(toplevel, &toplevel_listener, NULL);
	xdg_toplevel_set_title(toplevel, title);
	xdg_toplevel_set_app_id(toplevel, app_id);
	wl_surface_commit(surface);

	for (int i = 0; i < seconds * 20; i++) {
		if (wl_display_dispatch(display) < 0) {
			break;
		}
		usleep(50000);
		/* `redraw <seconds>`: after the first map, repaint once with a
		 * different colour and keep existing. Used by the idle/repaint
		 * checks; a normal client never takes this branch. */
		if (want_redraw && got_configure && !redraw_done) {
			redraw_now(0xffa53a6e);
			redraw_done = 1;
		}
	}

	printf("configured=%d %s\n", got_configure, got_configure ? "ok" : "missing");
	if (want_popup) {
		printf("popup-configured=%d %s\n", popup_configured, popup_configured ? "ok" : "missing");
	}
	fflush(stdout);

	if (popup != NULL) {
		xdg_popup_destroy(popup);
	}
	if (popup_xdg != NULL) {
		xdg_surface_destroy(popup_xdg);
	}
	if (popup_surface != NULL) {
		wl_surface_destroy(popup_surface);
	}
	if (popup_buffer != NULL) {
		wl_buffer_destroy(popup_buffer);
	}
	if (buffer != NULL) {
		wl_buffer_destroy(buffer);
	}
	xdg_toplevel_destroy(toplevel);
	xdg_surface_destroy(xdg_surface);
	wl_surface_destroy(surface);
	wl_display_disconnect(display);
	return (got_configure && (!want_popup || popup_configured)) ? 0 : 1;
}
