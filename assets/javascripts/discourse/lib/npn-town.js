// The place that Setup keeps for one that was picked: a town, or the state or
// country when it isn't in one. A picked town comes back as it is. Any other
// comes back by name only, and still has to be looked up for its `lat` and
// `lon`. Comes back as null when the place names none of the three.
export function townOf(place) {
  const { city, state, country, countrycode } = place;
  const address = [city, state, country].filter(Boolean).join(", ");
  if (!address) {
    return null;
  }
  return place.address === address
    ? place
    : { address, city, state, country, countrycode };
}
