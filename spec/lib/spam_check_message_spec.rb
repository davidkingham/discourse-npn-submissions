# frozen_string_literal: true

require "rails_helper"

# What leaves the forum when Discourse's AI plugin checks a new member's post for spam.
describe DiscourseNpnSubmissions::SpamCheckMessage do
  before { skip("Discourse's AI plugin isn't here") if !defined?(::DiscourseAi) }

  fab!(:llm) { Fabricate(:anthropic_model, name: "claude-haiku-4-5", vision_enabled: true) }
  fab!(:settings) { AiModerationSetting.create!(setting_type: :spam, llm_model: llm) }
  fab!(:category) { Fabricate(:category, name: "Landscapes") }
  fab!(:starter) { Fabricate(:user, username: "starter", email: "starter@example.com") }
  fab!(:topic) do
    Fabricate(
      :topic,
      user: starter,
      category: category,
      title: "Reeds in the fog at dawn",
      created_at: 90.days.ago,
    )
  end
  fab!(:first_post) do
    Fabricate(:post, topic: topic, user: starter, raw: "My reeds.", created_at: 60.days.ago)
  end
  fab!(:member) do
    Fabricate(
      :user,
      username: "Jane_Doe",
      name: "Jane Secretname",
      email: "jane+npn@janes-studio.example",
      ip_address: "1.2.3.4",
      registration_ip_address: "5.6.7.8",
      trust_level: TrustLevel[0],
      created_at: 30.minutes.ago,
    )
  end

  let(:scanner) { DiscourseAi::AiModeration::SpamScanner }
  let(:notice) { ProblemCheckTracker[:ai_spam_scan_errors] }
  let(:failed) { DiscourseAi::Completions::Endpoints::Base::CompletionFailed }

  before do
    freeze_time
    SiteSetting.npn_submissions_enabled = true
    SiteSetting.discourse_ai_enabled = true
    SiteSetting.ai_spam_detection_enabled = true

    # Everything that Discourse would send.
    ip_info = { location: "Moab, Utah", organization: "Canyon Net" }
    allow(DiscourseIpInfo).to receive(:get).and_return(ip_info)
    member.user_profile.update!(bio_raw: "Prints at https://janes-studio.example")
    member.user_stat.update!(time_read: 4321, topics_entered: 17, days_visited: 5)
  end

  def reply(**attrs)
    Fabricate(
      :post,
      topic: topic,
      user: member,
      reply_to_post_number: 1,
      raw: "Lovely light on these reeds.",
      created_at: 10.minutes.ago,
      **attrs,
    )
  end

  def text_for(post)
    scanner.text_content(scanner.build_target_content_msg(post))
  end

  # As if Discourse had dropped the modifier in an update.
  def without_the_modifier
    allow(DiscoursePluginRegistry).to receive(:apply_modifier).and_call_original
    allow(DiscoursePluginRegistry).to receive(:apply_modifier).with(
      described_class::MODIFIER,
      any_args,
    ) { |_, message, _| message }
  end

  def stub_claude(spam:)
    answer = { spam: spam, reason: "because" }.to_json
    events = [
      { type: "message_start", message: { usage: { input_tokens: 9 } } },
      { type: "content_block_delta", delta: { type: "text_delta", text: answer } },
      { type: "message_delta", delta: { stop_reason: "end_turn" }, usage: { output_tokens: 9 } },
    ]
    stub_request(:post, llm.url).to_return(
      body: events.map { |event| "data: #{event.to_json}\n\n" }.join,
    )
  end

  it "is exactly this for a reply" do
    Fabricate(:post, user: member, raw: "Hello,\n\nI am Jane.", created_at: 20.minutes.ago)

    expect(text_for(reply)).to eq(<<~TEXT.chomp)
      REPLY POST ANALYSIS
      - Topic title: Reeds in the fog at dawn
      - Category: Landscapes
      - Days since the previous post: 59

      Replying to this post:
      My reeds.

      Post Author Information:
      - Username: Jane_Doe
      - Minutes from signup to this post: 20
      - Other recent posts by this author:
        - Hello, I am Jane.
      #{described_class::CAUTION}

      Post Content (first 5000 chars):

      Lovely light on these reeds.
    TEXT
  end

  it "is exactly this for a new topic that was edited" do
    post = Fabricate(:post, user: member, raw: "Is this sharp?", created_at: 30.minutes.ago)
    post.topic.update!(title: "My first photograph here", category: category)
    post.update!(version: 2, last_version_at: 5.minutes.ago)

    expect(text_for(post)).to eq(<<~TEXT.chomp)
      NEW TOPIC POST ANALYSIS
      - Topic title: My first photograph here
      - Category: Landscapes

      Post Author Information:
      - Username: Jane_Doe
      - Minutes from signup to this post: 0
      - Edited: 25 minutes after posting
      #{described_class::CAUTION}

      Post Content (first 5000 chars):

      Is this sharp?
    TEXT
  end

  it "is the only thing about the member in the request to Claude" do
    request = stub_claude(spam: false)
    post = Fabricate(:post_with_uploaded_image, user: member, topic: topic)
    post.link_post_uploads

    Jobs::AiSpamScan.new.execute(post_id: post.id)

    body = nil
    expect(request.with { |sent| body = sent.body }).to have_been_requested.once
    expect(JSON.parse(body)["messages"].first).to eq(
      "role" => "user",
      "content" => described_class.build(post)[:content],
    )
    private_details = [
      "jane+npn",
      "janes-studio",
      "Secretname",
      "1.2.3.4",
      "5.6.7.8",
      "Moab",
      "Canyon Net",
      "4321",
      "starter",
    ]
    private_details.each { |detail| expect(body).not_to include(detail) }
    expect(AiSpamLog.find_by(post: post).payload).to eq(described_class.build(post)[:content])
    expect(notice).not_to be_failing
  end

  it "still lets the check hide spam and silence its author" do
    stub_claude(spam: true)
    post = reply(raw: "Cheap followers at https://followers.example")

    Jobs::AiSpamScan.new.execute(post_id: post.id, triggering_user_id: member.id)

    expect(post.reload).to be_hidden
    expect(member.reload).to be_silenced
  end

  it "is sent while the plugin is turned off too" do
    SiteSetting.npn_submissions_enabled = false
    post = reply
    expect(text_for(post)).to eq(described_class.build(post)[:content])
    expect(text_for(post)).not_to include(member.email)
  end

  it "leaves out what others wrote where the member's answer doesn't show it" do
    whisper = Fabricate(:whisper, topic: topic, raw: "Staff only: who is this?")
    deleted = Fabricate(:post, topic: topic, raw: "Deleted words.")
    deleted.trash!
    hidden = Fabricate(:post, topic: topic, raw: "Hidden words.", hidden: true)

    post = reply
    [whisper, deleted, hidden].each do |answered|
      post.update_columns(reply_to_post_number: answered.post_number)
      text = text_for(post)
      expect(text).not_to include("Replying to", answered.raw)
    end
  end

  it "has only the beginning of long posts, and only other posts that anyone can read" do
    first_post.update_columns(raw: "a" * 2000)
    secret = Fabricate(:topic, category: Fabricate(:private_category, group: Fabricate(:group)))
    Fabricate(:post, user: member, topic: secret, raw: "Words in a private category")
    Fabricate(:private_message_post, user: member, raw: "Words in a message")
    4.times { |i| Fabricate(:post, user: member, raw: "Public words #{i} #{"b" * 2000}") }

    post = reply
    post.update_columns(raw: "c" * 9000)
    text = text_for(post)

    expect(text.scan(/^  - .*/).map(&:length)).to eq([504] * 3)
    expect(text).not_to include("Words in a")
    expect(text[/a{50,}/].length).to eq(497)
    expect(text[/c{50,}/].length).to eq(5000)
  end

  it "has the links that come after the cut" do
    post = reply
    rest = "see [this](https://pills.example/a), www.pills.example and //pills.example/b"
    post.update_columns(raw: "#{"c" * 5000} #{rest} https://pills.example/a")

    expect(text_for(post)).to end_with(
      "Links in the rest of the post: " \
        "https://pills.example/a, www.pills.example, //pills.example/b",
    )
  end

  it "works for a topic or an author that is gone" do
    post = reply
    topic.trash!
    post.reload
    expect(described_class.build(post)[:content]).to include(
      "- Topic title: Reeds in the fog at dawn\n",
      "- Username: Jane_Doe\n",
    )

    post.user = nil
    expect(described_class.build(post)[:content]).not_to include("Post Author Information")
  end

  describe "after an update of Discourse" do
    it "nothing is sent when the text is Discourse's own again, and staff are told" do
      request = stub_claude(spam: false)
      without_the_modifier
      post = reply
      expect(text_for(post)).to include(member.email)

      expect { Jobs::AiSpamScan.new.execute(post_id: post.id) }.to raise_error(
        Jobs::HandledExceptionWrapper,
      )
      expect { scanner.test_post(post) }.to raise_error(failed, /discourse-npn-submissions/)

      expect(request).not_to have_been_requested
      expect(AiApiAuditLog.count + AiSpamLog.count).to eq(0)
      expect(notice).to be_failing
      expect(AdminNotice.problem.where(identifier: "ai_spam_scan_errors")).to be_present
      expect(post.reload).not_to be_hidden
      expect(member.reload).not_to be_silenced
    end

    it "nothing is sent when Discourse adds to the text" do
      request = stub_claude(spam: false)
      allow(scanner).to receive(:build_target_content_msg).and_wrap_original do |build, *args|
        message = build.call(*args)
        message.merge(content: "#{message[:content]}\n- Email: #{member.email}")
      end

      expect { scanner.perform_scan!(reply) }.to raise_error(failed)

      expect(request).not_to have_been_requested
    end

    it "nothing goes to a decision model then either" do
      request = stub_request(:any, /.*/)
      without_the_modifier
      settings.update!(decision_model: Fabricate(:decision_model))

      expect { scanner.perform_scan!(reply) }.to raise_error(failed)

      expect(request).not_to have_been_requested
      expect(notice).to be_failing
    end

    it "nothing is sent when the text can't be written, and staff are told" do
      request = stub_claude(spam: false)
      post = reply
      allow(described_class).to receive(:author_lines).and_raise(NoMethodError, "gone")

      expect { Jobs::AiSpamScan.new.execute(post_id: post.id) }.to raise_error(NoMethodError)

      expect(request).not_to have_been_requested
      expect(notice).to be_failing
    end

    it "members can post all the same" do
      without_the_modifier
      stub_claude(spam: false)

      post = PostCreator.create!(member, topic_id: topic.id, raw: "Lovely light on these reeds.")

      # The check is a job of its own, after the post is there for everyone.
      expect_enqueued_with(job: :ai_spam_scan, args: { post_id: post.id }) do
        Jobs::ProcessPost.new.execute(post_id: post.id)
      end
      expect { Jobs::AiSpamScan.new.execute(post_id: post.id) }.to raise_error(
        Jobs::HandledExceptionWrapper,
      )
      expect(Guardian.new(starter).can_see?(post.reload)).to eq(true)
    end

    it "the check still works with examples from staff" do
      request = stub_claude(spam: true)
      allow_any_instance_of(DiscourseAi::Agents::SpamDetector).to receive(:examples).and_return(
        [["An example", "An answer"]],
      )
      post = reply

      scanner.perform_scan!(post)

      expect(request.with { |sent| sent.body.include?("An example") }).to have_been_requested
      expect(post.reload).to be_hidden
    end

    it "other AI features go on" do
      DiscourseAi::Completions::Llm.with_prepared_responses(%w[Hello Hello]) do
        expect(llm.to_llm.generate("Hi", user: member, feature_name: "ai_helper")).to eq("Hello")
        expect(llm.to_llm.generate("Hi", user: member)).to eq("Hello")
      end
    end

    # Not a fault of this plugin. It tells us to look whether NPN's text should follow,
    # and whether the member's details moved. Then put the new lines here.
    it "Discourse's own text has no new pieces" do
      without_the_modifier
      allow(DiscourseIpInfo).to receive(:get) do |ip, **|
        { location: "Town of #{ip}", organization: "Canyon Net" }
      end
      PostStat.create!(
        post: (post = reply),
        typing_duration_msecs: 1200,
        composer_open_duration_msecs: 4500,
      )
      Fabricate(:post, user: member)
      edited = reply(created_at: 2.hours.ago)
      edited.revise(
        member,
        { raw: "See https://pills.example for more of these reeds." },
        force_new_version: true,
      )
      topic_starter = Fabricate(:post, user: member)

      pieces =
        [post, edited, topic_starter].flat_map do |checked|
          text_for(checked).scan(/^(- [A-Z][^:\n]*|\S[^\n]*):(?: |$)/).flatten
        end
      expect(pieces.uniq).to contain_exactly(
        "- In topic",
        "- Category",
        "- Topic started by",
        "- Topic age when posted",
        "- Time since the previous post",
        "Replying to starter's post",
        "Post Author Information",
        "- Username",
        "- Email",
        "- Account age",
        "- Total posts",
        "- Trust level",
        "- Registration Location",
        "- Minutes from signup to this post",
        "- Read time",
        "- Composer",
        "- Bio",
        "- Other recent posts by this author",
        "Post Content (first 5000 chars)",
        "- Edited",
        "- Links added since the original version",
        "- Last Location",
        "- Topic title",
      )
    end

    it "the classes that the last look goes through are still there" do
      DiscourseNpnSubmissions::SpamCheckExtension::TARGETS.each do |name, extension|
        target = name.safe_constantize
        expect(target&.ancestors).to include(extension), name
        method = extension.instance_methods(false).first
        expect(target.instance_method(method).super_method).to be_present, "#{name}##{method}"
      end
    end
  end
end
