#!/usr/bin/env python3
"""Convert Android vector drawables into template SVG imagesets.

Usage: android_vector_to_imageset.py <android res dir> <Assets.xcassets> <drawable name>...

Each `res/drawable*/<name>.xml` vector becomes `<name>.imageset/<name>.svg` (size = the
drawable's dp size, viewBox = its viewport), marked as a template image that keeps its
vector data, so SwiftUI tints it with the Android colour role and scales it crisply.
`@string/` path data is resolved from res/values*/; groups keep their transforms; colours
are dropped (template rendering) except alpha, which becomes fill-opacity. The output is
deterministic, so regenerating an icon gives the same bytes.
"""
import glob
import json
import os
import sys
import xml.etree.ElementTree as ET

A = "{http://schemas.android.com/apk/res/android}"


def load_strings(res):
    strings = {}
    for path in sorted(glob.glob(os.path.join(res, "values*", "*.xml"))):
        if os.path.basename(os.path.dirname(path)) != "values":
            continue
        try:
            root = ET.parse(path).getroot()
        except ET.ParseError:
            continue
        for item in root.iter("string"):
            if item.get("name") and item.text:
                strings[item.get("name")] = item.text.strip()
    return strings


def resolve(value, strings):
    if value and value.startswith("@string/"):
        return strings[value[len("@string/"):]]
    return value


def num(value, default):
    if value is None:
        return default
    return float(value.rstrip("dp").rstrip("di"))


def fmt(x):
    return ("%g" % x)


def group_transform(node):
    px, py = num(node.get(A + "pivotX"), 0), num(node.get(A + "pivotY"), 0)
    tx, ty = num(node.get(A + "translateX"), 0), num(node.get(A + "translateY"), 0)
    sx, sy = num(node.get(A + "scaleX"), 1), num(node.get(A + "scaleY"), 1)
    rot = num(node.get(A + "rotation"), 0)
    # Android applies scale and rotation about the pivot, then the translation.
    parts = []
    if tx or ty:
        parts.append("translate(%s %s)" % (fmt(tx), fmt(ty)))
    if px or py:
        parts.append("translate(%s %s)" % (fmt(px), fmt(py)))
    if rot:
        parts.append("rotate(%s)" % fmt(rot))
    if sx != 1 or sy != 1:
        parts.append("scale(%s %s)" % (fmt(sx), fmt(sy)))
    if px or py:
        parts.append("translate(%s %s)" % (fmt(-px), fmt(-py)))
    return " ".join(parts)


def alpha_of(color):
    """#AARRGGBB literal alpha, else opaque (theme attributes are tinted anyway)."""
    if color and color.startswith("#") and len(color) == 9:
        return int(color[1:3], 16) / 255
    return 1.0


def emit(node, strings, out, indent):
    for child in node:
        tag = child.tag
        if tag == "group":
            transform = group_transform(child)
            out.append("%s<g%s>" % (indent, ' transform="%s"' % transform if transform else ""))
            emit(child, strings, out, indent + "  ")
            out.append("%s</g>" % indent)
        elif tag == "clip-path":
            continue
        elif tag == "path":
            data = resolve(child.get(A + "pathData"), strings)
            fill = child.get(A + "fillColor")
            stroke = child.get(A + "strokeColor")
            attrs = ['d="%s"' % data]
            if fill:
                opacity = num(child.get(A + "fillAlpha"), 1) * alpha_of(fill)
                attrs.append('fill="#000000"')
                if opacity < 1:
                    attrs.append('fill-opacity="%s"' % fmt(round(opacity, 3)))
                if child.get(A + "fillType") == "evenOdd":
                    attrs.append('fill-rule="evenodd"')
            else:
                attrs.append('fill="none"')
            if stroke:
                attrs.append('stroke="#000000"')
                attrs.append('stroke-width="%s"' % fmt(num(child.get(A + "strokeWidth"), 0)))
                opacity = num(child.get(A + "strokeAlpha"), 1) * alpha_of(stroke)
                if opacity < 1:
                    attrs.append('stroke-opacity="%s"' % fmt(round(opacity, 3)))
                for key, svg in (("strokeLineCap", "stroke-linecap"), ("strokeLineJoin", "stroke-linejoin")):
                    if child.get(A + key):
                        attrs.append('%s="%s"' % (svg, child.get(A + key)))
            out.append("%s<path %s/>" % (indent, " ".join(attrs)))


def convert(res, assets, name, strings):
    matches = sorted(glob.glob(os.path.join(res, "drawable*", name + ".xml")))
    if not matches:
        sys.exit("no drawable named %s" % name)
    root = ET.parse(matches[0]).getroot()
    if root.tag != "vector":
        sys.exit("%s is not a vector drawable" % name)
    width, height = num(root.get(A + "width"), 24), num(root.get(A + "height"), 24)
    vw, vh = num(root.get(A + "viewportWidth"), width), num(root.get(A + "viewportHeight"), height)
    out = ['<svg xmlns="http://www.w3.org/2000/svg" width="%s" height="%s" viewBox="0 0 %s %s">'
           % (fmt(width), fmt(height), fmt(vw), fmt(vh))]
    emit(root, strings, out, "  ")
    out.append("</svg>")
    folder = os.path.join(assets, name + ".imageset")
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, name + ".svg"), "w") as f:
        f.write("\n".join(out) + "\n")
    contents = {
        "images": [{"filename": name + ".svg", "idiom": "universal"}],
        "info": {"author": "xcode", "version": 1},
        "properties": {"preserves-vector-representation": True, "template-rendering-intent": "template"},
    }
    with open(os.path.join(folder, "Contents.json"), "w") as f:
        json.dump(contents, f, indent=2, sort_keys=True)
        f.write("\n")


def main():
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    res, assets = sys.argv[1], sys.argv[2]
    strings = load_strings(res)
    for name in sys.argv[3:]:
        convert(res, assets, name, strings)


if __name__ == "__main__":
    main()
