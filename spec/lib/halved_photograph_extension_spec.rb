# frozen_string_literal: true

require "rails_helper"

# These use Discourse's real image tools, with nothing stubbed, so that they
# fail when Discourse changes how it halves a photograph over the upload limit.
describe DiscourseNpnSubmissions::HalvedPhotographExtension do
  fab!(:user)

  let(:fixtures) { File.expand_path("../fixtures/images", __dir__) }

  before do
    SiteSetting.npn_submissions_enabled = true
    SiteSetting.max_image_size_kb = 60
    SiteSetting.png_to_jpg_quality = 100
    SiteSetting.authorized_extensions = "jpg|jpeg|png|webp"
  end

  def upload_fixture(name, opts = {})
    # UploadCreator may rewrite the file in place, so work on a copy.
    tmp = Tempfile.new(["npn-halved", File.extname(name)])
    tmp.binmode
    tmp.write(File.binread(File.join(fixtures, name)))
    tmp.rewind
    UploadCreator.new(tmp, name, { force_optimize: true }.merge(opts)).create_for(user.id)
  end

  def without_the_fix
    SiteSetting.npn_submissions_enabled = false
    yield
  ensure
    SiteSetting.npn_submissions_enabled = true
  end

  # How coarsely the JPEG was saved (the average brightness step: about 19 at
  # quality 75 and 4 at 95) and whether it has its full colour detail.
  def jpeg_facts(upload)
    bytes = File.binread(Discourse.store.path_for(upload))
    facts = {}
    offset = 2
    until bytes.getbyte(offset + 1) == 0xDA
      marker = bytes.getbyte(offset + 1)
      length = bytes[offset + 2, 2].unpack1("n")
      body = bytes[offset + 4, length - 2]
      if marker == 0xDB && body.getbyte(0) == 0
        facts[:step] = body[1, 64].bytes.sum / 64.0
      elsif [0xC0, 0xC2].include?(marker)
        facts[:full_colour] = [7, 10, 13].map { |at| body.getbyte(at) }.uniq.one?
      end
      offset += 2 + length
    end
    facts
  end

  it "saves a photograph over the limit at a high quality with full colour detail" do
    upload = upload_fixture("over_limit.jpg")

    expect(upload).to be_persisted
    expect([upload.width, upload.height]).to eq([160, 120])
    expect(upload.filesize).to be < SiteSetting.max_image_size_kb.kilobytes
    expect(jpeg_facts(upload)).to match(step: be < 10, full_colour: true)
  end

  it "is still needed" do
    facts = without_the_fix { jpeg_facts(upload_fixture("over_limit.jpg")) }

    expect(facts).to match(step: be > 10, full_colour: false), <<~TEXT
      Discourse no longer saves a halved photograph at quality 75 (#{facts}).
      If the new quality is good, delete halved_photograph_extension.rb, its
      line in plugin.rb, this spec and its over_limit fixtures.
    TEXT
  end

  it "tries a lower quality before the photograph is halved a second time" do
    SiteSetting.max_image_size_kb = 21

    upload = upload_fixture("over_limit.jpg")

    expect([upload.width, upload.height]).to eq([160, 120])
    expect(jpeg_facts(upload)).to match(step: be_between(5, 10), full_colour: true)
  end

  it "accepts a heavily compressed photograph that only fits as Discourse saves it" do
    SiteSetting.max_image_size_kb = 20

    upload = upload_fixture("over_limit_compressed.jpg")

    expect(upload).to be_persisted
    expect([upload.width, upload.height]).to eq([320, 240])
    expect(upload.sha1).to eq(without_the_fix { upload_fixture("over_limit_compressed.jpg") }.sha1)
  end

  describe "when the quality can't be set" do
    it "saves the photograph as Discourse does" do
      stub_const(described_class, :QUALITIES, ["unusable"]) do
        upload = upload_fixture("over_limit.jpg")

        expect(upload).to be_persisted
        expect(upload.sha1).to eq(without_the_fix { upload_fixture("over_limit.jpg") }.sha1)
      end
    end

    it "makes Discourse's own call when that no longer takes a quality" do
      changed =
        Class.new do
          def self.thumbnail(input_path:, output_path:, operation:, scale:, output_format:)
            [:discourse, input_path, output_path, scale]
          end
        end
      changed.singleton_class.prepend(described_class)

      result =
        changed.thumbnail(
          input_path: "/in.jpeg",
          output_path: "/out.jpeg",
          operation: :optimized_image_downsize,
          scale: 0.5,
          output_format: "jpeg",
        )

      expect(result).to eq([:discourse, "/in.jpeg", "/out.jpeg", 0.5])
    end
  end

  describe "everything else" do
    def same_with_and_without_the_fix
      with = yield
      without = without_the_fix { yield }
      expect(with).to eq(without)
      with
    end

    def resized(from)
      to = Tempfile.new(%w[npn-resized .jpg])
      yield File.join(fixtures, from), to.path
      Digest::SHA1.file(to.path).hexdigest
    end

    it "leaves PNG and WebP images over the limit alone" do
      SiteSetting.max_image_size_kb = 30

      %w[over_limit.png over_limit.webp].each do |name|
        width, = same_with_and_without_the_fix { upload_fixture(name).then { [_1.width, _1.sha1] } }
        expect(width).to be <= 160
      end
    end

    it "leaves a photograph under the limit alone" do
      SiteSetting.max_image_size_kb = 100

      width, =
        same_with_and_without_the_fix do
          upload_fixture("over_limit.jpg").then { [_1.width, _1.sha1] }
        end
      expect(width).to eq(320)
    end

    it "leaves avatars, profile backgrounds and card backgrounds alone" do
      %w[avatar profile_background card_background].each do |type|
        same_with_and_without_the_fix { upload_fixture("over_limit.jpg", { type: }).sha1 }
      end
    end

    it "leaves smaller copies and other resizing alone" do
      same_with_and_without_the_fix do
        resized("over_limit.jpg") { |from, to| OptimizedImage.resize(from, to, 100, 75) }
      end
      same_with_and_without_the_fix do
        resized("over_limit.jpg") { |from, to| OptimizedImage.crop(from, to, 100, 75) }
      end
      same_with_and_without_the_fix do
        resized("over_limit.jpg") do |from, to|
          OptimizedImage.downsize(from:, to:, max_pixels: 9000)
        end
      end
    end
  end
end
