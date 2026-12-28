import { modifier } from "ember-modifier";

// A file from the computer. In some browsers a picture dragged out of a web page,
// this one included, says "Files" too, but it brings its HTML along.
export function isFileFromOutside({ dataTransfer }) {
  const types = Array.from(dataTransfer?.types || []);
  return types.includes("Files") && !types.includes("text/html");
}

function refuse(event) {
  if (!event.defaultPrevented && isFileFromOutside(event)) {
    event.preventDefault();
    event.dataTransfer.dropEffect = "none";
  }
}

// The browser opens a file that is dropped where nothing takes it, in place of
// the form or in a new tab. While a form shows, it refuses such a file, and the
// pointer says so.
export default modifier(() => {
  document.addEventListener("dragover", refuse);
  document.addEventListener("drop", refuse);
  return () => {
    document.removeEventListener("dragover", refuse);
    document.removeEventListener("drop", refuse);
  };
});
