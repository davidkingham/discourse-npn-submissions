# frozen_string_literal: true

require "rails_helper"

describe DiscourseNpnSubmissions::IccProfile do
  let(:fixtures) { File.expand_path("../fixtures/images", __dir__) }

  def read(name)
    described_class.read(File.join(fixtures, name))
  end

  it "reads the profile name and colour space from JPEG and PNG files" do
    expect(read("prophoto.jpg")).to eq(name: "ProPhoto RGB", space: "RGB")
    expect(read("prophoto.png")).to eq(name: "ProPhoto RGB", space: "RGB")
    expect(read("adobergb.jpg")).to eq(name: "Adobe RGB (1998)", space: "RGB")
    expect(read("p3.jpg")).to eq(name: "Display P3", space: "RGB")
    expect(read("srgb.jpg")).to eq(name: "sRGB IEC61966-2.1", space: "RGB")
    expect(read("unrecognised.jpg")).to eq(name: "Generic RGB Profile", space: "RGB")
  end

  # Core used to ship vendor/data/RT_sRGB.icm and convert to it. It no longer
  # does (resizing moved to libvips), so the bare profile comes from a fixture.
  it "reads a bare sRGB profile" do
    head = File.binread(File.join(fixtures, "srgb.jpg"), described_class::HEAD_BYTES)
    profile = described_class.parse(described_class.jpeg_profile(head))

    expect(profile[:name]).to match(/srgb/i)
  end

  it "accepts sRGB, Adobe RGB, Display P3, grayscale and unprofiled images only" do
    accepted = [
      nil,
      { name: "sRGB IEC61966-2.1", space: "RGB" },
      { name: "c2", space: "RGB" },
      { name: "uRGB", space: "RGB" },
      { name: "nRGB", space: "RGB" },
      { name: "A98C", space: "RGB" },
      { name: "uP3C", space: "RGB" },
      { name: "sP3C", space: "RGB" },
      { name: "Nikon Adobe RGB 4.0.0.3001", space: "RGB" },
      { name: "Display P3", space: "RGB" },
      { name: "Apple Wide Color Sharing Profile", space: "RGB" },
      { name: "Dot Gain 20%", space: "GRAY" },
    ]
    refused = [
      { name: "ProPhoto RGB", space: "RGB" },
      { name: "Color LCD", space: "RGB" },
      { name: "Pro uRGB", space: "RGB" },
      { name: "U.S. Web Coated (SWOP) v2", space: "CMYK" },
    ]

    expect(accepted.map { |profile| described_class.accepted?(profile) }).to all(be(true))
    expect(refused.map { |profile| described_class.accepted?(profile) }).to all(be(false))
  end

  it "returns nil for files with no readable profile" do
    truncated = Tempfile.new(%w[npn-icc .jpg])
    truncated.binmode
    truncated.write(File.binread(File.join(fixtures, "prophoto.jpg"), 60))
    truncated.flush

    expect(read("no_profile.jpg")).to be_nil
    expect(read("gray.jpg")).to be_nil
    expect(described_class.read(truncated.path)).to be_nil
    expect(described_class.read(__FILE__)).to be_nil
    expect(described_class.read("/nonexistent/photo.jpg")).to be_nil
  end
end
