# frozen_string_literal: true

require "rails_helper"

describe "Uploading a file with details saved in it" do
  fab!(:user) { Fabricate(:user, refresh_auto_groups: true) }

  let(:fixtures) { File.expand_path("../fixtures/images", __dir__) }

  before do
    SiteSetting.npn_submissions_enabled = true
    # Discourse allows the second only without the first.
    SiteSetting.composer_media_optimization_image_enabled = false
    SiteSetting.strip_image_metadata = false
    SiteSetting.authorized_extensions = "jpg|jpeg|png|webp|heic|tif|mp4|xmp"
    sign_in(user)
  end

  def upload(name, type: "composer")
    post "/uploads.json",
         params: {
           file: Rack::Test::UploadedFile.new(File.join(fixtures, name)),
           upload_type: type,
         }
    expect(response.status).to eq(200)
    Upload.find(response.parsed_body["id"])
  end

  def place_in?(record)
    bytes = File.binread(Discourse.store.path_for(record))
    bytes.match?(/Secret|10\.5123|10,30\.7/n) || bytes.include?([10, 1, 30, 1].pack("N4")) ||
      bytes.include?([10, 1, 30, 1].pack("V4"))
  end

  describe "POST /uploads.json" do
    %w[jpg png webp heic tif mp4 xmp].each do |extension|
      it "stores no place from a file that ends in #{extension}" do
        expect(place_in?(upload("details.#{extension}"))).to eq(false)
      end
    end

    it "makes smaller copies without the place" do
      copy = OptimizedImage.create_for(upload("details.jpg"), 60, 80)

      expect(copy).to be_persisted
      expect(place_in?(copy)).to eq(false)
    end

    it "stores no place from a profile picture" do
      expect(place_in?(upload("details.jpg", type: "avatar"))).to eq(false)
    end

    it "keeps the colour profile" do
      path = Discourse.store.path_for(upload("details.jpg"))

      expect(DiscourseNpnSubmissions::IccProfile.read(path)[:name]).to eq("Adobe RGB (1998)")
    end

    it "keeps the file as it came while the setting is off" do
      SiteSetting.npn_submissions_tidy_photograph_details = false

      expect(place_in?(upload("details.jpg"))).to eq(true)
    end
  end

  describe "a file that can't be tidied" do
    let(:extension) { DiscourseNpnSubmissions::PhotographDetailsExtension }

    def expect_as_it_came(bytes, name, reason)
      Tempfile.create(["given", File.extname(name)], binmode: true) do |file|
        file.write(bytes)
        file.rewind
        upload = nil
        log = track_log_messages { upload = UploadCreator.new(file, name).create_for(user.id) }

        expect(log.warnings.join).to match(/could not tidy.*#{reason}/m)
        expect(upload).to be_persisted
        expect(File.binread(Discourse.store.path_for(upload))).to eq(bytes)
      end
    end

    it "is stored as it came when the program fails halfway through writing" do
      Tempfile.create(%w[halfway .rb]) do |script|
        script.write('File.binwrite(ARGV[1], "half"); raise Errno::ENOSPC')
        script.flush

        stub_const(extension, "SCRIPT", script.path) do
          expect_as_it_came(File.binread(File.join(fixtures, "details.jpg")), "a.jpg", "No space")
        end
      end
    end

    it "is stored as it came when it is made to be slow" do
      list = "II*\0\x08\0\0\0".b + [600].pack("v") + [1, 1, 1, 0].pack("vvVV")

      stub_const(extension, "MAX_SECONDS", 0.5) do
        expect_as_it_came(list * 50_000, "slow.tif", "timeout")
      end
    end

    it "is stored as it came when it is made to fill the memory" do
      # Ruby notes every step of a search, so this one would take 2 GB.
      expect_as_it_came("<rdf:RDF <a:".b + "GPS" * 700_000, "large.xmp", "allocate memory")
    end
  end

  it "leaves the file it was given alone" do
    Tempfile.create(%w[details .jpg]) do |file|
      original = File.binread(File.join(fixtures, "details.jpg"))
      file.binmode
      file.write(original)
      file.rewind

      upload = UploadCreator.new(file, "details.jpg").create_for(user.id)

      expect(place_in?(upload)).to eq(false)
      expect(File.binread(file.path)).to eq(original)
    end
  end
end
