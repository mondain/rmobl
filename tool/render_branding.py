#!/usr/bin/env python3
"""Render the checked-in SVG artwork using system librsvg and Cairo."""

import ctypes
import ctypes.util
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ART = ROOT / "assets" / "branding"
RES = ROOT / "android" / "app" / "src" / "main" / "res"
IOS_ICONS = ROOT / "ios" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
ARGB32, RGB24 = 0, 1  # cairo_format_t


def library(name):
    path = ctypes.util.find_library(name)
    if not path:
        raise RuntimeError(f"Missing system library: {name}")
    return ctypes.CDLL(path)


cairo = library("cairo")
rsvg = library("rsvg-2")
gobject = library("gobject-2.0")
pixbuf = library("gdk_pixbuf-2.0")


def bind(lib, name, result, *args):
    function = getattr(lib, name)
    function.restype = result
    function.argtypes = args
    return function


ptr = ctypes.c_void_p
integer = ctypes.c_int
double = ctypes.c_double
new_surface = bind(cairo, "cairo_image_surface_create", ptr, integer, integer, integer)
new_context = bind(cairo, "cairo_create", ptr, ptr)
write_png = bind(cairo, "cairo_surface_write_to_png", integer, ptr, ctypes.c_char_p)
destroy_context = bind(cairo, "cairo_destroy", None, ptr)
destroy_surface = bind(cairo, "cairo_surface_destroy", None, ptr)
new_svg = bind(rsvg, "rsvg_handle_new_from_file", ptr, ctypes.c_char_p, ptr)
render_svg = bind(rsvg, "rsvg_handle_render_document", integer, ptr, ptr, ptr, ptr)
unref = bind(gobject, "g_object_unref", None, ptr)
load_pixbuf = bind(pixbuf, "gdk_pixbuf_new_from_file", ptr, ctypes.c_char_p, ptr)
add_alpha = bind(pixbuf, "gdk_pixbuf_add_alpha", ptr, ptr, integer, ctypes.c_ubyte, ctypes.c_ubyte, ctypes.c_ubyte)
save_pixbuf = bind(pixbuf, "gdk_pixbuf_savev", integer, ptr, ctypes.c_char_p, ctypes.c_char_p, ptr, ptr, ptr)


class Rectangle(ctypes.Structure):
    _fields_ = [("x", double), ("y", double), ("width", double), ("height", double)]


def render(sources, output, width, height, pixels=ARGB32):
    output.parent.mkdir(parents=True, exist_ok=True)
    surface = new_surface(pixels, width, height)
    context = new_context(surface)
    viewport = Rectangle(0, 0, width, height)
    try:
        for source in sources:
            handle = new_svg(str(ART / source).encode(), None)
            if not handle:
                raise RuntimeError(f"Could not load {source}")
            try:
                if not render_svg(handle, context, ctypes.byref(viewport), None):
                    raise RuntimeError(f"Could not render {source}")
            finally:
                unref(handle)
        if write_png(surface, str(output).encode()) != 0:
            raise RuntimeError(f"Could not write {output}")
    finally:
        destroy_context(context)
        destroy_surface(surface)


def main():
    background = "icon-background.svg"
    foreground = "icon-foreground.svg"
    icon = ROOT / "store" / "google-play" / "icon.png"
    render([background, foreground], icon, 512, 512)
    # Play's icon format requires an alpha channel, even for an opaque icon.
    image = load_pixbuf(str(icon).encode(), None)
    if not image:
        raise RuntimeError(f"Could not load {icon}")
    try:
        rgba = add_alpha(image, False, 0, 0, 0)
        if not rgba:
            raise RuntimeError(f"Could not add an alpha channel to {icon}")
        try:
            if not save_pixbuf(rgba, str(icon).encode(), b"png", None, None, None):
                raise RuntimeError(f"Could not write {icon}")
        finally:
            unref(rgba)
    finally:
        unref(image)
    render(["feature-graphic.svg"], ROOT / "store" / "google-play" / "feature-graphic.png", 1024, 500)
    for density, legacy, adaptive in [
        ("mdpi", 48, 108),
        ("hdpi", 72, 162),
        ("xhdpi", 96, 216),
        ("xxhdpi", 144, 324),
        ("xxxhdpi", 192, 432),
    ]:
        directory = RES / f"mipmap-{density}"
        render([background, foreground], directory / "ic_launcher.png", legacy, legacy)
        render([background], directory / "ic_launcher_background.png", adaptive, adaptive)
        render([foreground], directory / "ic_launcher_foreground.png", adaptive, adaptive)
    # iOS rounds the corners itself and rejects icons with an alpha channel.
    for image in json.loads((IOS_ICONS / "Contents.json").read_text())["images"]:
        points = float(image["size"].split("x")[0])
        pixels = round(points * int(image["scale"].removesuffix("x")))
        render([background, foreground], IOS_ICONS / image["filename"], pixels, pixels, RGB24)


if __name__ == "__main__":
    main()
