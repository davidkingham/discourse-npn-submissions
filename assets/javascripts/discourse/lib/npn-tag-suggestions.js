// Pure helpers for AI tag suggestions in the image forms. Kept free of
// components so the rules are unit-tested.

// The suggestions still worth showing: the ones the member hasn't already
// applied, compared case-insensitively, in the model's order.
export function pendingSuggestions(suggested, selected) {
  const chosen = new Set((selected || []).map((tag) => tag.toLowerCase()));
  return (suggested || []).filter((tag) => !chosen.has(tag.toLowerCase()));
}

// The upload id of the photograph suggestions are made for: the main (first)
// image, or null when there is none.
export function mainUploadId(images) {
  return images?.[0]?.upload?.id ?? null;
}
