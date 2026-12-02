// The browser features behind svg.gleam and svg_upload.gleam: choosing and
// reading a .svg file, parsing it as XML, and splitting attribute text into the
// numbers and path commands it holds.

import { Result$Ok, Result$Error, toList } from "./gleam.mjs";
import { Node$Node } from "./svg.mjs";

// Open a file picker for .svg files and call onFile(name, Ok(text)) with the
// chosen file, or onFile(name, Error(reason)) if it can't be read.
export function pickSvgFile(onFile) {
  const input = document.createElement("input");
  input.type = "file";
  input.accept = ".svg,image/svg+xml";
  input.addEventListener("change", () => {
    const file = input.files && input.files[0];
    if (!file) return;
    file.text().then(
      (text) => onFile(file.name, Result$Ok(text)),
      (error) => onFile(file.name, Result$Error(String(error?.message ?? error))),
    );
  });
  input.click();
}

// The document's root element as an svg.Node tree, or an Error saying why the
// text isn't SVG. Each element's style declarations override its attributes.
export function parseSvg(text) {
  const doc = new DOMParser().parseFromString(text, "image/svg+xml");
  if (doc.getElementsByTagName("parsererror").length > 0) {
    return Result$Error("it is not valid SVG (the XML could not be parsed)");
  }
  const root = doc.documentElement;
  if (!root || root.localName !== "svg") {
    return Result$Error("it is not an SVG image (its root element is not <svg>)");
  }
  return Result$Ok(toNode(root));
}

function toNode(el) {
  const attrs = new Map(Array.from(el.attributes, (a) => [a.localName, a.value]));
  for (const declaration of (attrs.get("style") ?? "").split(";")) {
    const colon = declaration.indexOf(":");
    if (colon > 0) {
      attrs.set(declaration.slice(0, colon).trim(), declaration.slice(colon + 1).trim());
    }
  }
  const children = Array.from(el.children, toNode);
  return Node$Node(el.localName, toList(Array.from(attrs)), toList(children));
}

// The path commands and numbers in text, in order: "M10-5.5.5z" scans as
// ["M", "10", "-5.5", ".5", "z"].
export function scan(text) {
  return toList(
    text.match(/[A-Za-z]|[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?/g) ?? [],
  );
}

// The number text starts with ("12.5px" is 12.5), or an Error if it has none.
export function parseNumber(text) {
  const n = parseFloat(text);
  return Number.isFinite(n) ? Result$Ok(n) : Result$Error(undefined);
}

// Each transform in a transform attribute, as its name and numbers:
// "translate(10 20) rotate(45)" is [#("translate", [10, 20]), #("rotate", [45])].
export function transforms(text) {
  return toList(
    Array.from(text.matchAll(/([A-Za-z]+)\s*\(([^)]*)\)/g), (m) => [
      m[1],
      toList((m[2].match(/[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?/g) ?? []).map(Number)),
    ]),
  );
}

export const cos = Math.cos;
export const sin = Math.sin;
export const tan = Math.tan;
export const atan2 = Math.atan2;
