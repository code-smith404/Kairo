/* Accessor shim for wlroots anonymous unions.
 *
 * translate-c flattens `struct wlr_xdg_surface`'s anonymous union
 * (toplevel/popup) and `struct wlr_input_device`'s device union into a single
 * member, so Zig cannot reach the fields it needs. A little C is the correct
 * fix: the compiler that understands C11 anonymous unions exposes them here.
 */

#define WLR_USE_UNSTABLE 1

#include <stdbool.h>
#include <wayland-server-core.h>
#include <wlr/types/wlr_output_layout.h>
#include <wlr/types/wlr_xdg_shell.h>
#include <wlr/types/wlr_input_device.h>
#include <wlr/types/wlr_keyboard.h>

struct wlr_xdg_toplevel *kairo_xdg_toplevel(struct wlr_xdg_surface *surface) {
	if (surface == NULL) {
		return NULL;
	}
	return surface->toplevel;
}

bool kairo_xdg_is_toplevel(struct wlr_xdg_surface *surface) {
	return surface != NULL && surface->role == WLR_XDG_SURFACE_ROLE_TOPLEVEL;
}

const char *kairo_xdg_app_id(struct wlr_xdg_surface *surface) {
	if (surface == NULL) {
		return NULL;
	}
	struct wlr_xdg_toplevel *toplevel = surface->toplevel;
	if (toplevel == NULL || toplevel->app_id == NULL || toplevel->app_id[0] == '\0') {
		return NULL;
	}
	return toplevel->app_id;
}

const char *kairo_xdg_title(struct wlr_xdg_surface *surface) {
	if (surface == NULL) {
		return NULL;
	}
	struct wlr_xdg_toplevel *toplevel = surface->toplevel;
	if (toplevel == NULL || toplevel->title == NULL || toplevel->title[0] == '\0') {
		return NULL;
	}
	return toplevel->title;
}

struct wlr_keyboard *kairo_device_keyboard(struct wlr_input_device *device) {
	if (device == NULL || device->type != WLR_INPUT_DEVICE_KEYBOARD) {
		return NULL;
	}
	return device->keyboard;
}

/* Returns false when the layout has no outputs yet. */
bool kairo_output_layout_box(struct wlr_output_layout *layout, int *x, int *y,
		int *width, int *height) {
	struct wlr_box *box = wlr_output_layout_get_box(layout, NULL);
	if (box == NULL) {
		return false;
	}
	*x = box->x;
	*y = box->y;
	*width = box->width;
	*height = box->height;
	return true;
}

/* Output name is a fixed array in some wlroots versions and a pointer in
 * others; this keeps the Zig side version-independent. */
const char *kairo_output_name(struct wlr_output *output) {
	return output->name;
}
