# frozen_string_literal: true

require "rails_helper"

# What a deleted account takes along.
describe DiscourseNpnSubmissions::UserExtension do
  fab!(:admin)
  fab!(:npn, :admin)
  fab!(:category)
  fab!(:leaving) { member("leaving", "leaving+npn@example.com") }
  fab!(:staying) { member("staying", "staying@example.com") }
  fab!(:topic) { Fabricate(:topic, user: leaving, category: category, title: "Reeds in the fog") }
  fab!(:first_post) { Fabricate(:post, topic: topic, user: leaving, raw: "My reeds in the fog.") }
  fab!(:critique) do
    Fabricate(:post, topic: topic, user: staying, raw: "I would crop a little from the left.")
  end
  fab!(:reply) { Fabricate(:post, topic: topic, user: leaving, raw: "Thank you, I will try that.") }
  fab!(:others_topic) do
    Fabricate(:topic, user: staying, category: category, title: "Frost on the pines")
  end
  fab!(:others_post) do
    Fabricate(:post, topic: others_topic, user: staying, raw: "My pines covered in frost.")
  end

  before { SiteSetting.npn_submissions_enabled = true }

  def member(username, email, **attrs)
    Fabricate(:user, username:, email:, trust_level: TrustLevel[1], created_at: 1.year.ago, **attrs)
  end

  # The steps of NPN's staff: the emptied first post goes to an account of NPN's
  # own, so that the critiques stay, and the replies are deleted for good.
  def close_account(user)
    Post
      .where(user_id: user.id, post_number: 1)
      .each do |post|
        post.revise(
          admin,
          { raw: "The photographer closed their account." },
          force_new_version: true,
        )
        PostOwnerChanger.new(
          post_ids: [post.id],
          topic_id: post.topic_id,
          new_owner: npn,
          acting_user: admin,
        ).change_owner!
      end
    Post
      .where(user_id: user.id)
      .each { |post| PostDestroyer.new(admin, post, force_destroy: true).destroy }

    delete_account(user)
  end

  def delete_account(user, **opts)
    expect(UserDestroyer.new(admin).destroy(user.reload, context: "asked for it", **opts)).to(
      be_destroyed,
    )
  end

  describe "the copies that the forms keep" do
    let(:metadata) { DiscourseNpnSubmissions::TopicMetadata }

    def submission(user, topic: nil, status: "submitted", words: "Words by #{user.username}")
      upload = Fabricate(:upload, user: user)
      row =
        DiscourseNpnSubmissions::Submission.create!(
          user: user,
          topic: topic,
          status: status,
          submission_type: "project",
          title: words,
          data: {
            method: "images",
            images: [{ upload_id: upload.id, note: words }],
            fields: {
              project_description: words,
            },
          },
        )
      row.submission_uploads.create!(upload: upload, role: "project_image", caption: words)
      metadata.save(topic, metadata.build(row)) if topic
      row
    end

    def rows(user)
      DiscourseNpnSubmissions::Submission.where(user_id: user.id)
    end

    def captions(user)
      DiscourseNpnSubmissions::SubmissionUpload.where(caption: "Words by #{user.username}")
    end

    def fields(topic)
      TopicCustomField.where(topic_id: topic.id).pluck(:name, :value).to_h
    end

    it "go, and everyone else's stay" do
      submission(leaving, topic: topic)
      submission(leaving, status: "draft")
      submission(leaving, status: "failed")
      submission(staying, topic: others_topic)
      submission(staying, status: "draft")
      others_rows = rows(staying).order(:id).map(&:attributes)
      others_fields = fields(others_topic)
      expect(fields(topic)[metadata::PROJECT_SUBMISSION_DATA_KEY]).to include("Words by leaving")

      close_account(leaving)

      expect(rows(leaving)).to be_empty
      expect(captions(leaving)).to be_empty
      expect(fields(topic).values.join).not_to include("Words by leaving")
      expect(fields(topic).keys & DiscourseNpnSubmissions::MemberCopies::TOPIC_FIELDS).to be_empty
      expect(fields(topic)).to include(metadata::SUBMISSION_TYPE_KEY => "project_critique")

      expect(rows(staying).order(:id).map(&:attributes)).to eq(others_rows)
      expect(captions(staying).count).to eq(2)
      expect(fields(others_topic)).to eq(others_fields)
      expect(critique.reload).to have_attributes(
        raw: "I would crop a little from the left.",
        user_id: staying.id,
        deleted_at: nil,
      )
      expect(topic.reload).to have_attributes(deleted_at: nil, user_id: npn.id)
    end

    it "go when the posts are deleted with the account" do
      submission(leaving, topic: topic)

      delete_account(leaving, delete_posts: true)

      expect(rows(leaving)).to be_empty
      expect(fields(topic).values.join).not_to include("Words by leaving")
    end

    it "go while the plugin is turned off" do
      submission(leaving, topic: topic)
      SiteSetting.npn_submissions_enabled = false

      close_account(leaving)

      expect(rows(leaving)).to be_empty
    end

    it "stay when the deletion fails after all" do
      submission(leaving, topic: topic)
      before = fields(topic)
      Post.where(user_id: leaving.id).update_all(user_id: npn.id)
      allow(StaffActionLogger).to receive(:new).and_raise("the log is broken")

      expect { delete_account(leaving) }.to raise_error("the log is broken")
      expect(User.exists?(leaving.id)).to eq(true)
      expect(rows(leaving).count).to eq(1)
      expect(fields(topic)).to eq(before)
    end

    it "belong to the other account when two are merged" do
      submission(leaving, topic: topic)
      before = fields(topic)

      UserMerger.new(leaving, staying, admin).merge!

      expect(User.exists?(leaving.id)).to eq(false)
      expect(rows(staying).map(&:title)).to eq(["Words by leaving"])
      expect(fields(topic)).to eq(before)
    end
  end

  shared_examples "the records of Discourse's AI plugin" do
    before { skip("Discourse's AI plugin isn't here") if !defined?(::DiscourseAi) }

    # What the spam check really sends.
    def checked_text(post)
      message = DiscourseAi::AiModeration::SpamScanner.build_target_content_msg(post)
      DiscourseAi::AiModeration::SpamScanner.text_content(message)
    end

    def spam_log(post, **attrs)
      AiSpamLog.create!(post: post, payload: checked_text(post), is_spam: false, **attrs)
    end

    def request(post, **attrs)
      AiApiAuditLog.create!(
        provider_id: AiApiAuditLog::Provider::OpenAI,
        feature_name: "spam_detection",
        user_id: Discourse.system_user.id,
        raw_request_payload: { messages: [{ role: "user", content: checked_text(post) }] }.to_json,
        raw_response_payload: "{}",
        feature_context: {
          post_id: post.id,
        },
        **attrs,
      )
    end

    def kept(*records)
      records.select { |record| record.class.exists?(record.id) }
    end

    it "go for first posts and for replies that are gone for good, and nobody else's do" do
      mine = [
        spam_log(first_post),
        spam_log(reply),
        request(first_post),
        request(reply),
        # A decision model's request doesn't say which post it was about.
        request(reply, feature_context: nil),
        request(first_post, feature_name: "spam_detection_test"),
      ]
      others = [
        spam_log(critique),
        spam_log(others_post),
        request(critique),
        request(others_post),
        request(critique, feature_context: nil),
      ]

      close_account(leaving)

      expect(kept(*mine)).to be_empty
      expect(kept(*others)).to eq(others)
    end

    it "stay when another member's record only mentions the one who left" do
      about =
        Fabricate(
          :post,
          topic: others_topic,
          user: staying,
          raw: "Write to leaving+npn@example.com\n- Username: leaving\n\n- Email: see above",
        )
      quote = Fabricate(:post, topic: others_topic, user: staying, raw: checked_text(first_post))
      answer =
        Fabricate(
          :post,
          topic: topic,
          user: staying,
          reply_to_post_number: first_post.post_number,
          raw: "An answer to the first post.",
        )
      others = [about, quote, answer].flat_map { |post| [spam_log(post), request(post)] }

      close_account(leaving)

      expect(kept(*others)).to eq(others)
    end

    it "go by the record's own author, also when two checks ran at once" do
      # The AI plugin notes the newest request, and that can be another member's.
      others_request = request(critique)
      mine = spam_log(reply, ai_api_audit_log_id: others_request.id)

      close_account(leaving)

      expect(kept(mine, others_request)).to eq([others_request])
    end

    it "stay for a post that someone else took over and that was checked again" do
      before = [spam_log(first_post), request(first_post)]
      PostOwnerChanger.new(
        post_ids: [first_post.id],
        topic_id: topic.id,
        new_owner: staying,
        acting_user: admin,
      ).change_owner!
      DiscourseNpnSubmissions::Submission.create!(
        user: leaving,
        topic: topic,
        status: "submitted",
        submission_type: "image",
      )
      after = [spam_log(Post.find(first_post.id)), request(Post.find(first_post.id))]
      PostDestroyer.new(admin, reply, force_destroy: true).destroy

      delete_account(leaving)

      expect(kept(*before, *after)).to eq(after)
    end

    it "go when the member had another address or name then" do
      old_address = spam_log(reply)
      PostDestroyer.new(admin, reply, force_destroy: true).destroy
      EmailChangeRequest.create!(
        user: leaving,
        old_email: leaving.email,
        new_email: "new@example.com",
        change_state: EmailChangeRequest.states[:complete],
      )
      leaving.primary_email.update!(email: "new@example.com")
      UsernameChanger.new(leaving, "left_long_ago", admin).change(asynchronous: false)
      # Changed by the member hub, which leaves no trace of the address before.
      leaving.reload.primary_email.update!(email: "newest@example.com")
      no_trace = spam_log(Fabricate(:post, topic: topic, user: leaving))
      leaving.primary_email.update!(email: "last@example.com")

      close_account(leaving)

      expect(kept(old_address, no_trace)).to be_empty
    end

    it "go when the member had another address and another name then" do
      old = [spam_log(reply), request(reply)]
      PostDestroyer.new(admin, reply, force_destroy: true).destroy
      UsernameChanger.new(leaving, "left_long_ago", admin).change(asynchronous: false)
      leaving.reload.primary_email.update!(email: "new@example.com")

      close_account(leaving)

      expect(kept(*old)).to be_empty
    end

    it "go with unusual names and addresses" do
      odd = member("Left_A.b", "o'neil&co+x_y%z@example.com")
      post = Fabricate(:post, topic: others_topic, user: odd)
      mine = [spam_log(post), request(post), request(post, feature_context: nil)]
      PostDestroyer.new(admin, post, force_destroy: true).destroy
      others =
        [member("LeftXA.b", "x@example.com"), member("Left_A.b2", "y@example.com")].map do |near|
          spam_log(Fabricate(:post, topic: others_topic, user: near))
        end

      delete_account(odd)

      expect(kept(*mine, *others)).to eq(others)
    end

    it "go by their author when a post has text that isn't valid" do
      mine, others =
        %w[\\ud800 \\u0000]
          .flat_map { |text| [[text, "someone@example.com"], ["someone", text]] }
          .map do |name, email|
            raw = "Post Author Information:\n- Username: #{name}\n\n- Email: #{email}\n\nWords."
            post = Fabricate(:post, topic: others_topic, user: staying, raw: raw)
            answer =
              Fabricate(
                :post,
                topic: others_topic,
                user: leaving,
                reply_to_post_number: post.post_number,
              )
            [answer, post].map { |checked| [spam_log(checked), request(checked)] }
          end
          .transpose
          .map(&:flatten)

      delete_account(leaving, delete_posts: true)

      expect(kept(*mine)).to be_empty
      expect(kept(*others)).to eq(others)
    end

    it "go with posts that are deleted with the account" do
      mine = [spam_log(first_post), request(first_post), spam_log(reply), request(reply)]
      others = [spam_log(critique), request(critique)]

      delete_account(leaving, delete_posts: true)

      expect(kept(*mine, *others)).to eq(others)
    end

    it "stay when the account is merged into another, and go with that one" do
      records = [spam_log(first_post), request(first_post), spam_log(reply), request(reply)]
      others = spam_log(Fabricate(:post, topic: topic, user: member("third", "third@example.com")))

      UserMerger.new(leaving, staying, admin).merge!
      expect(kept(*records)).to eq(records)

      delete_account(staying, delete_posts: true)
      expect(kept(*records, others)).to eq([others])
    end

    it "stay when a user that was never saved is destroyed" do
      Post.where(id: critique.id).update_all(user_id: nil)
      others = [
        request(critique, user_id: nil),
        request(critique, feature_name: "translation", post_id: critique.id, feature_context: nil),
      ]

      User.new.destroy!

      expect(kept(*others)).to eq(others)
    end

    it "stay when a stranger had the same name for a while" do
      records = [spam_log(critique), request(critique)]
      UsernameChanger.new(staying, "renamed", admin).change(asynchronous: false)
      staying.reload.primary_email.update!(email: "elsewhere@example.com")
      early = member("staying", "stranger@example.com")
      delete_account(early)
      expect(kept(*records)).to eq(records)

      # Also when nobody wrote the new name down.
      UserHistory.where(target_user_id: staying.id).delete_all
      late = member("staying", "stranger2@example.com", created_at: 1.minute.from_now)
      delete_account(late)
      expect(kept(*records)).to eq(records)
    end

    it "stay when the one who left had taken the name of a merged account" do
      merged = member("merged", "merged@example.com")
      post = Fabricate(:post, topic: others_topic, user: merged)
      records = [spam_log(post), request(post)]
      merged.primary_email.update!(email: "elsewhere@example.com")
      UserMerger.new(merged, staying, admin).merge!
      UsernameChanger.new(leaving, "merged", admin).change(asynchronous: false)

      close_account(leaving)

      expect(kept(*records)).to eq(records)
    end

    it "stay when the one who left had taken over another member's address" do
      records = [spam_log(critique), request(critique)]
      address = staying.email
      staying.primary_email.update!(email: "elsewhere@example.com")
      leaving.primary_email.update!(email: address)

      close_account(leaving)

      expect(kept(*records)).to eq(records)
    end

    it "stay when someone else has the address or the name now" do
      newcomer = member("newcomer", "newcomer@example.com")
      others = spam_log(Fabricate(:post, topic: others_topic, user: newcomer))
      EmailChangeRequest.create!(
        user: leaving,
        old_email: newcomer.email,
        new_email: leaving.email,
        change_state: EmailChangeRequest.states[:complete],
      )
      UsernameChanger.new(newcomer, "renamed", admin).change(asynchronous: false)
      close_account(leaving)
      expect(kept(others)).to eq([others])

      second = member("newcomer", "second@example.com")
      delete_account(second)
      expect(kept(others)).to eq([others])
    end

    it "include the member's own requests and those about their posts" do
      mine = [
        request(
          first_post,
          feature_name: "translation",
          post_id: first_post.id,
          feature_context: nil,
        ),
        request(critique, feature_name: "ai_helper", user_id: leaving.id),
      ]
      others = [
        request(critique, feature_name: "translation", post_id: critique.id, feature_context: nil),
        request(critique, feature_name: "ai_helper", user_id: staying.id, topic_id: topic.id),
      ]
      SiteSetting.discourse_ai_enabled = false
      DiscourseNpnSubmissions::Submission.create!(
        user: leaving,
        topic: topic,
        status: "submitted",
        submission_type: "image",
      )

      close_account(leaving)

      expect(kept(*mine, *others)).to eq(others)
    end

    it "don't stop a deletion on a forum without the AI plugin" do
      hide_const("AiSpamLog")
      hide_const("AiApiAuditLog")
      SiteSetting.discourse_ai_enabled = false

      close_account(leaving)

      expect(User.exists?(leaving.id)).to eq(false)
    end
  end

  describe "the AI plugin's records of what NPN sends" do
    include_examples "the records of Discourse's AI plugin"

    it "go by who had the name then, when members had the same one after each other" do
      first = spam_log(critique)
      UsernameChanger.new(staying, "renamed", admin).change(asynchronous: false)
      second = member("staying", "second@example.com", created_at: 1.minute.ago)
      second_post = Fabricate(:post, topic: others_topic, user: second)
      freeze_time(1.minute.from_now)
      seconds = [spam_log(second_post), request(second_post)]
      freeze_time(1.minute.from_now)
      UsernameChanger.new(second, "renamed_too", admin).change(asynchronous: false)
      third = member("third", "third@example.com")
      UsernameChanger.new(third, "staying", admin).change(asynchronous: false)

      delete_account(third)
      expect(kept(first, *seconds)).to eq([first, *seconds])

      PostDestroyer.new(admin, second_post, force_destroy: true).destroy
      delete_account(second)
      expect(kept(first, *seconds)).to eq([first])

      PostDestroyer.new(admin, critique, force_destroy: true).destroy
      staying.topics.each { |own| own.update!(user: npn) }
      Post.where(user_id: staying.id).update_all(user_id: npn.id)
      delete_account(staying)
      expect(kept(first)).to be_empty
    end

    it "stay after a merge when someone else had the name for a while since then" do
      record = spam_log(reply)
      PostDestroyer.new(admin, reply, force_destroy: true).destroy
      freeze_time(1.minute.from_now)
      UserMerger.new(leaving, staying, admin).merge!
      bystander = member("bystander", "bystander@example.com")
      UsernameChanger.new(bystander, "leaving", admin).change(asynchronous: false)
      freeze_time(1.minute.from_now)
      UsernameChanger.new(bystander, "renamed", admin).change(asynchronous: false)

      delete_account(bystander)

      expect(kept(record)).to eq([record])
    end

    it "go with the other account after a merge, also when a newcomer has the name" do
      records = [spam_log(reply), request(reply)]
      freeze_time(1.minute.from_now)
      UserMerger.new(leaving, staying, admin).merge!
      member("leaving", "newcomer@example.com", created_at: Time.zone.now)

      delete_account(staying, delete_posts: true)

      expect(kept(*records)).to be_empty
    end

    it "go with a post of the member's own when someone else had the name before" do
      UsernameChanger.new(staying, "renamed", admin).change(asynchronous: false)
      freeze_time(1.minute.from_now)
      newcomer = member("staying", "newcomer@example.com")
      post = Fabricate(:post, topic: others_topic, user: newcomer)
      records = [spam_log(post), request(post)]

      delete_account(newcomer, delete_posts: true)

      expect(kept(*records)).to be_empty
    end

    it "don't have the member's address" do
      expect(spam_log(reply).payload).to include("- Username: leaving\n")
      expect(spam_log(reply).payload).not_to include("@example.com")
    end
  end

  # From before SpamCheckMessage. Fails when Discourse changes its text, but the records
  # on the forum don't change with it.
  describe "the AI plugin's records with Discourse's own text" do
    before do
      allow(DiscoursePluginRegistry).to receive(:apply_modifier).and_call_original
      allow(DiscoursePluginRegistry).to receive(:apply_modifier).with(
        DiscourseNpnSubmissions::SpamCheckMessage::MODIFIER,
        any_args,
      ) { |_, message, _| message }
    end

    include_examples "the records of Discourse's AI plugin"

    it "have the member's address" do
      expect(spam_log(reply).payload).to include(
        "- Username: leaving\n\n- Email: leaving+npn@example.com\n",
      )
    end
  end
end
