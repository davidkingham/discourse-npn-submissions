# frozen_string_literal: true

require "rails_helper"

# The files details.* were made for these specs. Each has a made-up position
# (10.5123 S, 20.5456 W) and made-up place names that start with "Secret", in
# every block its format has for them. The JPEG, PNG and WebP are turned by their
# orientation mark, and the JPEG has a second picture after its end, as cameras
# write a preview.
describe DiscourseNpnSubmissions::PhotographDetails do
  let(:fixtures) { File.expand_path("../fixtures/images", __dir__) }

  def read(name)
    File.binread(File.join(fixtures, name))
  end

  def clean(name)
    described_class.clean(read(name))
  end

  # The position as EXIF writes it: 10 degrees and 30 minutes, as fractions.
  def exif_position(order)
    [10, 1, 30, 1].pack("#{order}4")
  end

  def place_in?(bytes)
    bytes.match?(/Secret|10\.5123|10,30\.7|loci.{8}[^\0]/mn) ||
      bytes.include?(exif_position("N")) || bytes.include?(exif_position("V"))
  end

  %w[jpg png webp tif heic mp4 xmp].each do |extension|
    it "takes the place out of a file that ends in #{extension}" do
      name = "details.#{extension}"

      expect(place_in?(read(name))).to eq(true)
      expect(place_in?(clean(name))).to eq(false)
    end

    it "changes nothing the second time for #{extension}" do
      cleaned = clean("details.#{extension}")

      expect(described_class.clean(cleaned)).to eq(cleaned)
    end
  end

  %w[jpg webp tif heic mp4 xmp].each do |extension|
    it "keeps the layout of a file that ends in #{extension}" do
      name = "details.#{extension}"

      expect(clean(name).bytesize).to eq(read(name).bytesize)
    end
  end

  %w[jpg png webp].each do |extension|
    it "keeps the picture and its colour profile for #{extension}" do
      Dir.mktmpdir do |dir|
        before, after =
          {
            before: read("details.#{extension}"),
            after: clean("details.#{extension}"),
          }.map do |name, bytes|
            path = File.join(dir, "#{name}.#{extension}")
            File.binwrite(path, bytes)
            [FastImage.size(path), DiscourseNpnSubmissions::IccProfile.read(path)]
          end

        expect(after).to eq(before)
        expect(after.last[:name]).to eq("Adobe RGB (1998)")
      end
    end
  end

  %w[jpg png webp].each do |extension|
    it "keeps the camera, name, copyright, licence and orientation for #{extension}" do
      cleaned = clean("details.#{extension}")

      expect(cleaned).to include("TestCam", "A_Photographer", "C_Photographer", "L_Licence")
      # The orientation field: a short number, one of them, which is 6.
      expect(cleaned).to match(/\x01\x12\0\x03\0\0\0\x01\0\x06|\x12\x01\x03\0\x01\0\0\0\x06\0/n)
    end
  end

  it "keeps a caption" do
    expect(clean("details.jpg")).to include("D_Caption")
  end

  it "keeps the compressed picture of a JPEG to the byte" do
    original = read("details.jpg")
    start = original.rindex("\xFF\xDA".b, original.index("\xFF\xD9".b, 5000))
    finish = original.index("\xFF\xD9".b, start)

    expect(clean("details.jpg").byteslice(start..finish)).to eq(original.byteslice(start..finish))
  end

  it "never reaches the picture when the position's address is wrong" do
    original = read("details.jpg")
    exif = original.index("Exif\0\0".b) + 6
    order = original.byteslice(exif, 2) == "II" ? %w[v V] : %w[n N]
    entry = original.index([0x8825, 4, 1].pack("#{order[0]}2#{order[1]}"), exif)
    picture = original.index("\xFF\xDA".b, 5000)

    (picture...(picture + 600)).step(7) do |address|
      damaged = original.dup
      damaged[entry + 8, 4] = [address - exif].pack(order[1])
      cleaned = described_class.clean(damaged)

      expect(cleaned.byteslice(picture, 600)).to eq(original.byteslice(picture, 600))
    end
  end

  it "takes out what only the camera's maker can read, but only with a place" do
    block = ->(marker, text) { [0xFF, marker, text.bytesize + 2].pack("CCn") + text }
    makers = block.(0xE7, "MAKER M_Block") + block.(0xEB, "JP M_Signature")
    original = read("details.jpg")
    no_place = read("srgb.jpg")

    expect(described_class.clean(original.dup.insert(2, makers))).not_to include("M_")
    expect(described_class.clean(no_place.dup.insert(2, makers))).to include(makers)
  end

  # What cameras write without a position: a version, and with GPS on but no
  # satellites also the list, the status and the map datum.
  [[0], [0, 8, 9, 18], [0, 9, 18, 30]].each do |tags|
    it "returns a file as it was when its GPS fields are only #{tags.join(", ")}" do
      entry = ->(tag, value) { [tag, 1, 4, value].pack("vvVV") }
      exif = "II*\0\x08\0\0\0\x01\0".b + [0x8825, 4, 1, 26].pack("vvVV") + "\0\0\0\0"
      exif += [tags.size].pack("v") + tags.map { |tag| entry.(tag, 0x0302) }.join + "\0\0\0\0"
      block = "\xFF\xE1".b + [exif.bytesize + 8].pack("n") + "Exif\0\0" + exif
      photograph = read("srgb.jpg").insert(2, block)

      expect(described_class.clean(photograph)).to eq(photograph)
    end
  end

  it "keeps the rest of an XMP block whole" do
    list = ->(attributes, fields) do
      "<rdf:RDF xmlns:GPSTool='http://example.com/' #{attributes}>#{fields}" \
        "<dc:rights>C_Photographer</dc:rights></rdf:RDF>"
    end
    nothing =
      list.(
        "photoshop:City=''",
        "<exif:GPSVersionID>2.3.0.0</exif:GPSVersionID><photoshop:City></photoshop:City>" \
          "<photoshop:State />",
      )
    place = "<photoshop:City>Secrettown</photoshop:City>"
    empty_first = list.("", "<photoshop:City />#{place}")

    expect(described_class.clean(nothing)).to eq(nothing)
    expect(described_class.clean(empty_first)).to eq(empty_first.sub(place) { " " * place.size })
  end

  it "takes a position out of a video that writes it without zeros in front" do
    video = "\0\0\0\x20ftypmp42\0\0\0\x2Cmoov\xA9xyz\0\x10\x15\xC7".b

    expect(described_class.clean(video + "+45.4317+7.3713/")).to eq(video + " " * 16)
  end

  describe "the texts of a PNG" do
    def chunk(type, data)
      [data.bytesize].pack("N") + type + data + [Zlib.crc32(type + data)].pack("N")
    end

    def written_out(bytes)
      "\nexif\n  #{bytes.bytesize}\n#{bytes.unpack1("H*").scan(/.{1,72}/).join("\n")}\n"
    end

    # The type and the data of every block. Fails on a wrong checksum.
    def chunks(png)
      position = 8
      list = []
      while position < png.bytesize
        length, type = png.byteslice(position, 8).unpack("Na4")
        data = png.byteslice(position + 8, length)
        break if data.bytesize < length
        expect(png.byteslice(position + 8 + length, 4).unpack1("N")).to eq(Zlib.crc32(type + data))
        list << [type, data]
        position += length + 12
      end
      list
    end

    def texts(png)
      chunks(png).filter_map do |type, data|
        case type
        when "zTXt"
          Zlib.inflate(data.split("\0\0", 2).last)
        when "tEXt"
          data
        when "iTXt"
          data.include?("\0\x01\0\0\0") ? Zlib.inflate(data.split("\0\x01\0\0\0", 2).last) : data
        end
      end
    end

    # As it is, or back from the lines of hexadecimal.
    def plain(text)
      digits = text[/\n *\d+\n(\h[\h\n]*)\z/, 1]
      digits ? [digits.delete("\n")].pack("H*") : text
    end

    let(:xmp) { read("details.xmp").sub("</rdf:RDF>", "<dc:rights>C_Text</dc:rights></rdf:RDF>") }
    let(:exif) do
      jpeg = read("details.jpg")
      "Exif\0\0".b + jpeg.byteslice(jpeg.index("Exif\0\0".b) + 6, 1500)
    end
    let(:iptc) do
      [[90, "Secrettown"], [116, "C_Text"]].map do |number, text|
          [0x1C, 2, number, text.size].pack("CCCn") + text
        end
        .join
    end

    it "takes the place out, and keeps the rest of the same text" do
      with_place = [
        chunk("iTXt", "XML:com.adobe.xmp\0\x01\0\0\0".b + Zlib.deflate(xmp)),
        chunk("zTXt", "Raw profile type exif\0\0".b + Zlib.deflate(written_out(exif))),
        chunk("tEXt", "Raw profile type exif\0".b + written_out(exif)),
        chunk("tEXt", "Raw profile type iptc\0".b + written_out(iptc)),
      ]
      cleaned = described_class.clean(read("details.png").insert(33, with_place.join))
      found = texts(cleaned).map { |text| plain(text) }

      expect(place_in?(cleaned)).to eq(false)
      expect(found.any? { |text| place_in?(text) }).to eq(false)
      expect(found.count { |text| text.include?("C_Text") }).to eq(2)
      expect(found.count { |text| text.include?("TestCam") && text.include?("Exif\0\0MM") }).to eq(
        2,
      )
      expect(chunks(cleaned).map(&:first)).to include("eXIf", "iTXt", "IDAT", "IEND")
    end

    it "removes a text that is only a place, or that nobody can unpack" do
      remove = [
        chunk("tEXt", "exif:GPSLatitude\0".b + "10/1, 30/1, 44/1"),
        chunk("zTXt", "photoshop:City\0\0".b + Zlib.deflate("Secrettown")),
        chunk("zTXt", "Broken\0\0not packed".b),
      ]
      cleaned = described_class.clean(read("details.png").insert(33, remove.join))

      remove.each { |text| expect(cleaned).not_to include(text) }
      expect(chunks(cleaned).size).to eq(chunks(read("details.png")).size)
    end

    it "keeps every text without a place as it was" do
      keep = [
        chunk("tEXt", "exif:Model\0TestCam".b),
        chunk("tEXt", "exif:GPSVersionID\0....".b),
        chunk("zTXt", "Title\0\0".b + Zlib.deflate("A tree")),
        chunk("zTXt", "Raw profile type icm\0\0".b + Zlib.deflate(written_out("colours"))),
        chunk("tEXt", "Raw profile type exif\0in another form".b),
      ]
      picture = chunk("IHDR", "x") + keep.join + chunk("IDAT", "y") + chunk("IEND", "") + "after"
      png = "\x89PNG\r\n\x1A\n".b + picture

      expect(described_class.clean(png)).to eq(png)
    end

    it "keeps the checksums right in a PNG that breaks off" do
      whole = read("details.png")
      rest = whole.byteslice(whole.index("IDAT"), 60)
      cleaned = described_class.clean(whole.byteslice(0, whole.index("IDAT") + 60))

      expect(place_in?(cleaned)).to eq(false)
      expect(chunks(cleaned).map(&:first)).to include("eXIf", "iTXt")
      expect(cleaned).to end_with(rest)
    end
  end

  it "leaves a picture alone that looks like a video's position by chance" do
    pixels = ".3,/6/+1-05151.12-32.62/12-.0--/,.0+".b

    expect(described_class.clean(read("details.tif") + pixels)).to eq(clean("details.tif") + pixels)
  end

  it "leaves a black-and-white picture alone that has a video's name in it by chance too" do
    picture = "BM".b + "\0" * 52 + "moov" + "+1.23-4.56/" + "loci\0\0\0\0" + "\x30" * 40

    expect(described_class.clean(picture)).to eq(picture)
  end

  it "takes a position out of the video behind a phone's moving photograph" do
    cleaned = described_class.clean(read("details.jpg") + read("details.mp4"))

    expect(cleaned).to eq(clean("details.jpg") + clean("details.mp4"))
  end

  it "keeps the mark that turns the picture when a wrong number leads to it" do
    list = ->(*fields) do
      [fields.size].pack("n") + fields.map { |f| f.pack("nnNN") }.join + "\0" * 4
    end
    turned = [0x0112, 3, 1, 6 << 16]
    start = "\xFF\xD8\xFF\xE1\0\x46Exif\0\0MM\0*\0\0\0\x08".b
    # The position's list says that a value of 60 bytes stands at the very start.
    position = list.call([2, 1, 60, 0])

    # The right place of that list, and one inside the first list.
    [38, 12].each do |place|
      photograph =
        start + list.call(turned, [0x8825, 4, 1, place]) + position + "\0" * 6 + "\xFF\xD9".b

      expect(described_class.clean(photograph)).to include(turned.pack("nnNN"))
    end
  end

  it "leaves the maker's notes when the position's list holds only filling" do
    fields = [[0x927C, 7, 8, 56], [0x8825, 4, 1, 38]].map { |f| f.pack("nnNN") }.join
    filling = [1, 0xEA1C, 7, 4, 0, 0].pack("nnnNNN")
    tiff = "MM\0*\0\0\0\x08\0\x02".b + fields + "\0" * 4 + filling + "a camera"

    expect(described_class.clean(tiff)).to eq(tiff)
    jpeg = "\xFF\xD8\xFF\xE1".b + [tiff.bytesize + 8].pack("n") + "Exif\0\0" + tiff + "\xFF\xD9".b
    expect(described_class.clean(jpeg)).to eq(jpeg)
  end

  it "leaves an archive alone, because it has checksums" do
    archive = "PK\x03\x04".b + read("details.jpg")

    expect(described_class.clean(archive)).to eq(archive)
  end

  it "returns a file without such details as it was" do
    %w[no_profile.jpg gray.jpg srgb.jpg adobergb.jpg p3.jpg].each do |name|
      expect(clean(name)).to eq(read(name))
    end
  end

  it "never fails on a damaged file, or makes it larger" do
    random = Random.new(1)

    %w[jpg png webp tif heic mp4 xmp].each do |extension|
      original = read("details.#{extension}")
      20.times do
        damaged = original.byteslice(0, random.rand(1..original.bytesize))
        5.times { damaged.setbyte(random.rand(damaged.bytesize), random.rand(256)) }

        expect(described_class.clean(damaged).bytesize).to be <= damaged.bytesize
      end
    end
  end
end
