// How a raw file and the finished photograph are compared: with a slider over one
// another when they have the same shape, side by side when the crop changed it.
export const COMPARE_MODES = ["slider", "side_by_side"];

// The server cuts a longer note (RawFile::NOTE_MAX_LENGTH).
export const RAW_NOTE_MAX = 1000;

// An export can be a pixel or two off.
const SAME_SHAPE = 0.015;

export function aspectRatio(image) {
  return image?.width > 0 && image?.height > 0
    ? image.width / image.height
    : null;
}

export function sameShape(one, other) {
  const a = aspectRatio(one);
  const b = aspectRatio(other);
  return !!a && !!b && Math.abs(a / b - 1) <= SAME_SHAPE;
}

// The photographer's own choice goes first: the same shape can still be a
// different crop, and a slider would then jump.
export function compareMode(chosen, raw, finished) {
  if (COMPARE_MODES.includes(chosen)) {
    return chosen;
  }
  return sameShape(raw, finished) ? "slider" : "side_by_side";
}
