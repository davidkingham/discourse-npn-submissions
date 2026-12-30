# frozen_string_literal: true

require "rails_helper"

describe DiscourseNpnSubmissions::HeicUploadExtension do
  fab!(:user)

  let(:fixtures) { File.expand_path("../fixtures/images", __dir__) }
  let(:refusal) { I18n.t("npn_submissions.errors.heic_not_shown") }

  before do
    SiteSetting.npn_submissions_enabled = true
    SiteSetting.authorized_extensions = "jpg|jpeg|heic|avif|mp4"
  end

  def upload_bytes(bytes, name)
    file = Tempfile.new(["npn-heic", File.extname(name)])
    file.binmode
    file.write(bytes)
    file.rewind
    UploadCreator.new(file, name).create_for(user.id)
  end

  def fixture(name)
    File.binread(File.join(fixtures, name))
  end

  def file_type_box(*brands)
    body = "ftyp#{brands.first}\0\0\0\0#{brands.join}"
    [body.bytesize + 4].pack("N") + body + "\0\0\0\bfree" + brands.join
  end

  it "refuses a HEIC photograph and asks for a JPG" do
    upload = upload_bytes(fixture("photo.heic"), "photo.heic")

    expect(upload).not_to be_persisted
    expect(upload.errors.full_messages).to contain_exactly(refusal)
  end

  it "knows a HEIC photograph under another name, or with another format listed first" do
    renamed = upload_bytes(fixture("photo.heic"), "photo.jpg")
    listed_later = upload_bytes(file_type_box("mif1", "heic"), "photo.heic")

    expect(renamed.errors.full_messages).to contain_exactly(refusal)
    expect(listed_later.errors.full_messages).to contain_exactly(refusal)
  end

  it "accepts a photograph a phone turned into a JPG and still calls HEIC" do
    expect(upload_bytes(fixture("srgb.jpg"), "photo.heic").errors.full_messages).to be_empty
  end

  it "leaves AVIF, video and empty files alone" do
    uploads = [
      upload_bytes(file_type_box("avif", "mif1", "miaf"), "photo.avif"),
      upload_bytes(file_type_box("isom", "mp42"), "clip.mp4"),
      upload_bytes("", "photo.jpg"),
    ]

    expect(uploads.flat_map { |upload| upload.errors.full_messages }).not_to include(refusal)
  end

  it "does nothing when the plugin is off" do
    SiteSetting.npn_submissions_enabled = false

    expect(upload_bytes(fixture("photo.heic"), "photo.heic")).to be_persisted
  end
end
