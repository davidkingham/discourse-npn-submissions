// The server's side of a member's drafts, as DraftStore keeps them, and of their
// uploads. The connection can hold an upload, or be slow, silent or gone.
export default class DraftServer {
  #time = Date.UTC(2026, 11, 23, 18);
  #nextId = 100;

  constructor() {
    this.reset();
  }

  reset() {
    this.drafts = [];
    // Every save, as [method, id, body].
    this.saves = [];
    // Uploads on their way: { name, finish(), drop() }. Only while `holding`.
    this.uploads = [];
    this.holding = false;
    this.online = true;
    // The names of all files sent so far.
    this.sent = [];
  }

  // `pretender` and `helper` as an acceptance test gets them.
  serve(pretender, helper) {
    // What a browser does when the connection drops: no status at all.
    const drop = (request) => {
      setTimeout(() => request.onerror(new Event("error")));
      return new Promise(() => {});
    };
    // Core throws in tests when a request that doesn't care is dropped, so only
    // the drafts and the uploads go through this connection.
    const whileOnline = (answer) => (request) =>
      this.online ? answer(request) : drop(request);
    pretender.get(
      "/npn-submissions/drafts",
      whileOnline(() => helper.response({ drafts: [...this.drafts].reverse() }))
    );
    pretender.post(
      "/npn-submissions/drafts",
      whileOnline(({ requestBody }) =>
        helper.response(this.#save("POST", null, JSON.parse(requestBody)))
      )
    );
    pretender.put(
      "/npn-submissions/drafts/:id",
      whileOnline(({ params, requestBody }) =>
        helper.response(
          this.#save("PUT", Number(params.id), JSON.parse(requestBody))
        )
      )
    );
    pretender.delete(
      "/npn-submissions/drafts/:id",
      whileOnline(({ params }) => {
        this.discard(Number(params.id));
        return helper.response({});
      })
    );
    pretender.get("/npn-submissions/daily-limit", () =>
      helper.response({ limit_reached: false })
    );
    pretender.get("/npn-submissions/weekly-challenge", () =>
      helper.response({ challenge: null, between_challenges: false })
    );
    pretender.get("/npn-submissions/descriptive-tags", () =>
      helper.response({ constrained: false, tags: [] })
    );
    pretender.post("/uploads.json", (request) => {
      const { name } = request.requestBody.get("file");
      this.sent.push(name);
      if (!this.online) {
        return drop(request);
      }
      const answer = helper.response(photograph(name));
      if (!this.holding) {
        return answer;
      }
      return new Promise((resolve) => {
        this.uploads.push({
          name,
          finish: () => resolve(answer),
          drop: () => drop(request),
        });
      });
    });
  }

  add(draft) {
    const added = {
      id: this.#nextId++,
      updated_at: this.#now(),
      title: "",
      ...draft,
    };
    this.drafts.push(added);
    return added;
  }

  discard(id) {
    this.drafts = this.drafts.filter((draft) => draft.id !== id);
  }

  find(id) {
    return this.drafts.find((draft) => draft.id === id);
  }

  finish(name) {
    this.#take(name).finish();
  }

  drop(name) {
    this.#take(name).drop();
  }

  // The names of the photographs in a draft, each with its note.
  photographs(id) {
    return (this.find(id).data.images ?? []).map(({ upload_id, note }) =>
      [nameOf(upload_id), note].filter(Boolean).join(": ")
    );
  }

  #take(name) {
    const index = this.uploads.findIndex((upload) => upload.name === name);
    return this.uploads.splice(index, 1)[0];
  }

  #save(method, id, { form_key, seen_at, ...words }) {
    delete words.user_id;
    this.saves.push([method, id, words]);
    const own = this.drafts.find(({ data }) => data?.saved_by === form_key);
    const draft = own ?? this.find(id);
    const data = { ...words.data, saved_by: form_key };
    const images = (data.images ?? []).map(({ upload_id, note }) => ({
      ...photograph(nameOf(upload_id)),
      note,
    }));
    if (draft && (own || draft.updated_at === seen_at)) {
      Object.assign(draft, words, { data, images, updated_at: this.#now() });
      return { submission: { ...draft }, kept_both: false };
    }
    const added = this.add({ ...words, data, images });
    return { submission: { ...added }, kept_both: !!draft };
  }

  #now() {
    this.#time += 1000;
    return new Date(this.#time).toISOString();
  }
}

// The same file always gets the same id, as on the real server.
const names = [];

function photograph(name) {
  if (!names.includes(name)) {
    names.push(name);
  }
  return {
    id: names.indexOf(name) + 1,
    url: "/images/discourse-logo-sketch-small.png",
    original_filename: name,
    filesize: 1000,
  };
}

function nameOf(id) {
  return names[id - 1];
}
