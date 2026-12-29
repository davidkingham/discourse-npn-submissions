import { modifier } from "ember-modifier";

// Puts the keyboard at the heading of a form that the member opened from
// somewhere else on the forum. There the browser loads no new page, so one who
// has the forum read aloud heard nothing of the form, and the keyboard was
// still in the site header. Now they hear the heading, or why there is no form,
// and Tab goes on into the form. A page that the browser does load is read from
// the top, so that one is left alone. So is a member who is writing a reply.
export default modifier((element, [model]) => {
  const heading = element.querySelector(".alert, h2");
  if (
    heading &&
    model.cameFromForum &&
    !document.activeElement?.closest("#reply-control")
  ) {
    heading.tabIndex = -1;
    heading.focus({ preventScroll: true });
  }
});
