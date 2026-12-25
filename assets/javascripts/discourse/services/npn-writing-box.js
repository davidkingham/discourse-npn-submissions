import { tracked } from "@glimmer/tracking";
import Service, { service } from "@ember/service";
import { USER_OPTION_COMPOSITION_MODES } from "discourse/lib/constants";
import { richEditorLoads } from "../lib/npn-rich-editor";

// Which editor the text fields on a page get. DEditor shows no box at all when
// the code of the rich editor doesn't come, and says nothing. So the fields wait
// for that code first. Without it they all get DEditor's plain Markdown box, for
// as long as the form is open. The member's own choice of editor stays as it is.
class WritingBox {
  @tracked ready;
  @tracked richEditorLost = false;

  // The field that says so for the whole form: the first one.
  @tracked first = null;

  #fields = new Set();

  constructor(loading) {
    this.ready = !loading;
    loading
      ?.catch((e) => {
        // eslint-disable-next-line no-console
        console.warn("[npn-submissions] the rich editor didn't load", e);
        this.richEditorLost = true;
      })
      .then(() => (this.ready = true));
  }

  get forcedMode() {
    return this.richEditorLost
      ? USER_OPTION_COMPOSITION_MODES.markdown
      : undefined;
  }

  get unused() {
    return this.#fields.size === 0;
  }

  add(field) {
    if (this.unused) {
      this.first = field;
    }
    this.#fields.add(field);
  }

  remove(field) {
    this.#fields.delete(field);
    if (this.first === field) {
      this.first = this.#fields.values().next().value ?? null;
    }
  }
}

export default class NpnWritingBox extends Service {
  @service currentUser;

  #current = null;

  // The fields that are on the page together share one answer, also those that
  // the member opens later.
  join(field) {
    this.#current ??= new WritingBox(
      this.currentUser?.useRichEditor ? this.loadRichEditor() : null
    );
    this.#current.add(field);
    return this.#current;
  }

  // The next form asks again.
  leave(field) {
    this.#current?.remove(field);
    if (this.#current?.unused) {
      this.#current = null;
    }
  }

  loadRichEditor() {
    return richEditorLoads();
  }
}
