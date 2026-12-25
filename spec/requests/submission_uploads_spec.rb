# frozen_string_literal: true

require "rails_helper"

describe "The uploads of drafts and submissions" do
  fab!(:group)
  fab!(:user) { Fabricate(:user, trust_level: TrustLevel[1]) }
  fab!(:other_user) { Fabricate(:user, trust_level: TrustLevel[1]) }
  fab!(:moderator)
  fab!(:admin)
  fab!(:category)
  fab!(:tag) { Fabricate(:tag, name: "landscape") }
  fab!(:upload) { Fabricate(:upload, user: user) }
  fab!(:other_upload) { Fabricate(:upload, user: other_user) }

  before do
    SiteSetting.tagging_enabled = true
    SiteSetting.authorized_extensions = "png|jpg|pdf"
    SiteSetting.npn_submissions_enabled = true
    SiteSetting.npn_submissions_allowed_groups = group.id.to_s
    SiteSetting.npn_submissions_critique_category_id = category.id.to_s
    SiteSetting.npn_submissions_project_category_id = category.id.to_s
    group.add(user)
    group.add(other_user)
    sign_in(user)
  end

  def image_data(upload_id, note: "")
    {
      feedback_focus: "artistic",
      images: [{ upload_id: upload_id, note: note }],
      tags: %w[landscape],
      fields: {
        feedback_requested: "Does it work?",
      },
    }
  end

  def pdf_data(pdf_upload_id)
    {
      method: "pdf",
      feedback_focus: "artistic",
      pdf_upload_id: pdf_upload_id,
      representative_image_upload_id: upload.id,
      tags: %w[landscape],
      fields: {
        project_description: "Reeds",
        creative_direction: "Quiet",
        feedback_requested: "Does it work?",
        project_intent: "web",
      },
    }
  end

  def send_form(verb, path, type, data)
    public_send(
      verb,
      "/npn-submissions/#{path}.json",
      params: {
        submission_type: type,
        critique_style: "standard",
        title: "Reeds in the fog",
        data: data,
      },
      as: :json,
    )
    response.parsed_body
  end

  def save_draft(type, data)
    send_form(:post, "drafts", type, data)["submission"]
  end

  def not_available
    "One or more uploads are not available to you."
  end

  def drafts
    get "/npn-submissions/drafts.json"
    response.parsed_body["drafts"]
  end

  # Every place in a draft that holds a file.
  def everywhere(*ids)
    list = ids.map { |id| { upload_id: id, note: "Note #{id}" } }
    [
      { images: list },
      { alternates: list },
      { pdf_upload_id: ids.last },
      { representative_image_upload_id: ids.last },
      { metadata_screenshot_upload_id: ids.last },
      { main_upload_id: ids.first, additional_images: list.drop(1) },
    ]
  end

  def files_of(draft)
    [
      *draft["images"],
      *draft["alternates"],
      draft["pdf"],
      draft["representative_image"],
      draft["metadata_screenshot"],
    ].compact
  end

  it "come with a draft when its member can use them" do
    everywhere(other_upload.id, upload.id).each do |data|
      # Once as it is made and once as it is saved again.
      draft = save_draft("project", data)
      expect(files_of(draft).pluck("id")).to eq([upload.id])
      send_form(:put, "drafts/#{draft["id"]}", "project", data)
      expect(files_of(response.parsed_body["submission"]).pluck("id")).to eq([upload.id])
      expect(response.body).not_to include(other_upload.url)
    end
    everywhere(other_upload.id).each { |data| save_draft("project", data) }

    expect(drafts.flat_map { |draft| files_of(draft).pluck("id") }.uniq).to eq([upload.id])
    expect(response.body).to include(upload.url)
    expect(response.body).not_to include(other_upload.url)
  end

  it "come with a draft that couldn't be posted" do
    save_draft("image", image_data(upload.id))
    save_draft("image", image_data(other_upload.id))
    DiscourseNpnSubmissions::Submission.update_all(status: "failed")

    expect(drafts.flat_map { |draft| files_of(draft).pluck("id") }).to eq([upload.id])
  end

  it "come with the drafts of both members who uploaded the same photograph" do
    ids =
      [user, other_user].map do |member|
        sign_in(member)
        file = Rack::Test::UploadedFile.new(file_from_fixtures("logo.png"))
        post "/uploads.json", params: { file: file, type: "composer" }
        response.parsed_body["id"]
      end
    expect(ids.uniq.size).to eq(1)

    [user, other_user].each do |member|
      sign_in(member)
      save_draft("image", image_data(ids.first, note: "Fog"))
      expect(drafts.sole["images"].sole).to include("id" => ids.first, "note" => "Fog")
    end
  end

  it "stay with a member whose other account was merged into this one" do
    UserMerger.new(other_user, user, Discourse.system_user).merge!
    save_draft("image", image_data(other_upload.id))

    expect(files_of(drafts.sole).pluck("id")).to eq([other_upload.id])
  end

  it "are all there in the admin's lists" do
    save_draft("image", image_data(other_upload.id))
    sign_in(admin)
    get "/admin/npn-submissions/drafts.json"

    draft = response.parsed_body["submissions"].sole
    expect(files_of(draft).pluck("id")).to eq([other_upload.id])
  end

  it "are all there in a post that a moderator changed" do
    id = send_form(:post, "submissions", "image", image_data(upload.id))["submission"]["id"]
    photograph = Fabricate(:upload, user: moderator)
    sign_in(moderator)
    send_form(:put, "submissions/#{id}", "image", image_data(photograph.id))
    expect(response.status).to eq(200)

    [moderator, user].each do |reader|
      sign_in(reader)
      get "/npn-submissions/submissions/#{id}/edit.json"
      images = response.parsed_body["submission"]["images"]
      expect(images.sole).to include("id" => photograph.id, "url" => photograph.url)
    end
  end

  it "are looked at before a preview or a post is made, wherever they are named" do
    id = other_upload.id
    other_pdf = Fabricate(:upload, user: other_user, original_filename: "b.pdf", extension: "pdf")
    forms = [
      ["image", image_data(id)],
      ["image", image_data(upload.id).except(:images).merge(main_upload_id: id)],
      ["image", image_data(upload.id).merge(metadata_screenshot_upload_id: id)],
      ["project", pdf_data(id)],
      ["project", pdf_data(upload.id).merge(representative_image_upload_id: id)],
      ["project", pdf_data(upload.id).merge(representative_image_upload_id: other_pdf.id)],
      ["project", pdf_data(upload.id).merge(alternates: [{ upload_id: id }])],
      ["project", pdf_data(upload.id).merge(hang_image_upload_id: id)],
      ["project", pdf_data(upload.id).merge(hang_order_image_upload_ids: [id])],
    ]

    %w[preview submissions].each do |path|
      forms.each do |type, data|
        expect { send_form(:post, path, type, data) }.not_to change(Topic, :count)
        expect(response.status).to eq(422)
        expect(response.parsed_body["errors"]).to eq([not_available])
      end
    end
  end

  describe "when another request changes the draft while it is being posted" do
    def draft
      DiscourseNpnSubmissions::Submission.last
    end

    def meanwhile(&block)
      allow(DiscourseNpnSubmissions::DailyLimit).to receive(:check!, &block)
    end

    def expect_no_post(type, data, message)
      expect { send_form(:post, "submissions", type, data) }.not_to change(Topic, :count)
      expect(response.status).to eq(422)
      expect(response.parsed_body["errors"]).to eq([message])
      expect(draft.status).to eq("draft")
    end

    it "checks what will be posted" do
      pdf = Fabricate(:upload, user: user, original_filename: "a.pdf", extension: "pdf")
      other_pdf = Fabricate(:upload, user: other_user, original_filename: "b.pdf", extension: "pdf")

      meanwhile { draft.update!(data: pdf_data(other_pdf.id)) }
      expect_no_post("project", pdf_data(pdf.id), not_available)

      meanwhile { draft.update!(data: image_data(other_upload.id)) }
      expect_no_post("image", image_data(upload.id), not_available)

      meanwhile { draft.update!(data: image_data(upload.id).merge(images: [])) }
      expect_no_post("image", image_data(upload.id), "At least one image is required.")
    end

    it "posts the photographs that belong to the words" do
      photograph = Fabricate(:upload, user: user)
      meanwhile { draft.update!(data: image_data(photograph.id)) }
      submission = send_form(:post, "submissions", "image", image_data(upload.id))["submission"]

      expect(submission["images"].pluck("id")).to eq([photograph.id])
      expect(Post.last.raw).to include(photograph.short_url)
      expect(Post.last.raw).not_to include(upload.short_url)
    end

    it "leaves a submission that the other request posted" do
      topic = Fabricate(:topic, user: user, category: category)
      allow_any_instance_of(PostCreator).to receive(:create).and_raise("Too late")
      allow(ActiveRecord::Base).to receive(
        :transaction,
      ).and_wrap_original do |run, *args, **opts, &block|
        run.call(*args, **opts, &block)
      rescue => e
        draft.update_columns(status: "submitted", topic_id: topic.id) if e.message == "Too late"
        raise
      end
      submission = send_form(:post, "submissions", "image", image_data(upload.id))["submission"]

      expect(response.status).to eq(200)
      expect(submission).to include("status" => "submitted", "topic_id" => topic.id)
      expect(draft).to have_attributes(status: "submitted", error_message: nil)
    end
  end

  # The oldest versions could mark a submission as failed although it was posted.
  # Its member can go on changing it as a draft.
  it "come with a topic as they were posted" do
    ids = [upload.id, Fabricate(:upload, user: user).id]
    images = { method: "images", images: ids.map { |id| { upload_id: id } } }
    id = send_form(:post, "submissions", "project", pdf_data(nil).merge(images))["submission"]["id"]
    row = DiscourseNpnSubmissions::Submission.find(id)
    row.update_columns(status: "failed")
    changed = pdf_data(nil).merge(images, alternates: [{ upload_id: other_upload.id }])
    send_form(:put, "drafts/#{id}", "project", changed)

    get "/t/#{row.topic_id}.json"
    expect(response.status).to eq(200)
    expect(response.parsed_body["npn_creative_direction"]).to eq("Quiet")
    shown = response.parsed_body["npn_project_images"]
    expect(shown["originals"].pluck("upload_id")).to eq(ids)
    expect(shown["alternates"]).to eq([])
    expect(response.body).not_to include(other_upload.url)
  end

  describe "when a form names a number that no file has yet" do
    let(:number) { Upload.maximum(:id) + 50 }

    def named
      {
        method: "images",
        images: [{ upload_id: upload.id }, { upload_id: number }],
        alternates: [{ upload_id: number.to_s }],
        metadata_screenshot_upload_id: number,
        representative_image_upload_id: number,
        hang_image_upload_id: number,
        hang_order_image_upload_ids: [number, upload.id],
      }
    end

    def upload_later
      freeze_time(10.minutes.from_now)
      Fabricate(:upload, id: number, user: other_user)
    end

    def expect_only_own(id)
      row = DiscourseNpnSubmissions::Submission.find(id)
      get "/npn-submissions/submissions/#{id}/edit.json"
      expect(files_of(response.parsed_body["submission"]).pluck("id").uniq).to eq([upload.id])
      sign_in(moderator)
      get "/npn-submissions/submissions/#{id}/edit.json"
      expect(files_of(response.parsed_body["submission"]).pluck("id").uniq).to eq([upload.id])
      get "/t/#{row.topic_id}.json"
      expect(response.parsed_body.dig("npn_project_images", "originals").pluck("upload_id")).to eq(
        [upload.id],
      )
      expect(response.parsed_body.dig("npn_project_images", "alternates")).to eq([])
      expect(row.referenced_uploads.uniq).to eq([upload])
    end

    it "doesn't keep it in a post" do
      id =
        send_form(:post, "submissions", "project", pdf_data(nil).merge(named))["submission"]["id"]
      upload_later
      expect(
        DiscourseNpnSubmissions::Submission.find(id).data["hang_order_image_upload_ids"],
      ).to eq([nil, upload.id])
      expect_only_own(id)
    end

    it "doesn't put it in a preview" do
      allow(DiscourseNpnSubmissions::Submitter).to receive(
        :validate!,
      ).and_wrap_original do |run, *args|
        run.call(*args)
        Fabricate(:upload, id: number, user: other_user, original_filename: "later.png")
      end
      named = image_data(upload.id).merge(metadata_screenshot_upload_id: number)
      markdown = send_form(:post, "preview", "image", named)["markdown"]

      expect(markdown).to include(upload.short_url)
      expect(markdown).not_to include(Upload.find(number).short_url)
    end

    it "doesn't keep it when a post is changed" do
      own = pdf_data(nil).merge(method: "images", images: [{ upload_id: upload.id }])
      id = send_form(:post, "submissions", "project", own)["submission"]["id"]
      send_form(:put, "submissions/#{id}", "project", pdf_data(nil).merge(named))
      expect(response.status).to eq(200)
      upload_later
      expect(DiscourseNpnSubmissions::Submission.find(id).data).to include(
        "alternates" => [{ "upload_id" => nil }],
        "hang_image_upload_id" => nil,
      )
      expect_only_own(id)
    end

    it "doesn't post the file with a draft that hasn't changed since" do
      data =
        pdf_data(nil).merge(
          method: "images",
          images: [{ upload_id: upload.id }],
          alternates: [{ upload_id: number }],
        )
      save_draft("project", data)
      later = upload_later
      post "/npn-submissions/submissions.json",
           params: {
             draft_id: DiscourseNpnSubmissions::Submission.last.id,
             submission_type: "project",
             critique_style: "standard",
             title: "Reeds in the fog",
             data: data,
           },
           as: :json

      expect(response.status).to eq(200)
      expect(response.body).not_to include(later.url)
      expect_only_own(response.parsed_body["submission"]["id"])
    end

    it "doesn't let the file in when a post from before this check is saved with another title" do
      own = pdf_data(nil).merge(method: "images", images: [{ upload_id: upload.id }])
      id = send_form(:post, "submissions", "project", own)["submission"]["id"]
      row = DiscourseNpnSubmissions::Submission.find(id)
      kept = row.data.merge("alternates" => [{ "upload_id" => number }])
      row.update_columns(title: "Reeds at dawn", data: kept)
      later = upload_later
      send_form(:put, "submissions/#{id}", "project", kept)

      expect(response.status).to eq(200)
      expect(response.body).not_to include(later.url)
      expect_only_own(id)
    end

    it "doesn't show the file in a post from before this check" do
      own = pdf_data(nil).merge(method: "images", images: [{ upload_id: upload.id }])
      id = send_form(:post, "submissions", "project", own)["submission"]["id"]
      row = DiscourseNpnSubmissions::Submission.find(id)
      row.update_columns(data: row.data.merge(named.deep_stringify_keys))
      upload_later
      expect_only_own(id)
    end
  end

  it "stay when their member saves a post again with new ones" do
    id = send_form(:post, "submissions", "image", image_data(upload.id))["submission"]["id"]
    freeze_time(10.minutes.from_now)
    photograph = Fabricate(:upload, user: user)
    send_form(:put, "submissions/#{id}", "image", image_data(photograph.id, note: "Fog"))
    expect(response.parsed_body["submission"]["images"].sole).to include("id" => photograph.id)

    get "/npn-submissions/submissions/#{id}/edit.json"
    expect(response.parsed_body["submission"]["images"].sole).to include(
      "id" => photograph.id,
      "note" => "Fog",
    )
    expect(Post.last.raw).to include(photograph.short_url)
  end

  it "don't break the list of drafts when something else is in their place" do
    save_draft("project", { pdf_upload_id: [upload.id], images: [{ upload_id: { a: 1 } }] })
    save_draft("image", image_data(upload.id))

    expect(drafts.flat_map { |draft| files_of(draft).pluck("id") }).to eq([upload.id])
  end

  it "take one query to check, however many there are" do
    shared = Fabricate.times(4, :upload, user: other_user)
    shared.each { |photograph| UserUpload.create!(upload: photograph, user: user) }
    images = ->(uploads) { { images: uploads.map { |photograph| { upload_id: photograph.id } } } }
    save_draft("project", images.call(shared))
    save_draft("project", images.call(Fabricate.times(4, :upload, user: user)))

    queries = track_sql_queries { expect(drafts.sum { |draft| files_of(draft).size }).to eq(8) }
    expect(queries.grep(/FROM "?user_uploads/).size).to be_between(1, 2)
  end
end
