// What a member may type for a web address without its https://: a name with a
// dot in it ("example.com", "www.example.com/reeds"), and no spaces or "@".
const BARE_ADDRESS = /^[^\s/?#@:]+\.[^\s/?#@:.]{2,}(:\d+)?([/?#]\S*)?$/;

// The address with https:// in front if it was left out. Anything that isn't
// an address comes back as it was typed.
export function completeLink(value) {
  const link = (value || "").trim();
  if (link.startsWith("//")) {
    return `https:${link}`;
  }
  return BARE_ADDRESS.test(link) ? `https://${link}` : link;
}
