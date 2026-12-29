# frozen_string_literal: true

module DiscourseNpnSubmissions
  # Takes the place where a photograph was made out of an uploaded file: the
  # position, and the fields for city, state, country and the like. Everything
  # else stays: the name, the copyright and licence, the caption, the camera
  # settings, the colour profile and the mark that turns the picture.
  #
  # The place is overwritten where it stands, so nothing in the file moves. In a
  # JPEG, PNG or WebP, the formats the forum shows as photographs, only the
  # blocks beside the picture are opened, never the picture itself. Any other
  # file (HEIC, TIFF, camera raw, PSD, video, sidecar) is searched whole. Only a
  # packed text in a PNG has to be packed again.
  #
  # A file without a place comes back as it was.
  module PhotographDetails
    # Sizes in bytes of the TIFF value types.
    TYPE_SIZES = {
      1 => 1,
      2 => 1,
      3 => 2,
      4 => 4,
      5 => 8,
      6 => 1,
      7 => 1,
      8 => 2,
      9 => 4,
      10 => 8,
      11 => 4,
      12 => 8,
      13 => 4,
    }.freeze
    GPS_IFD = 0x8825
    # Version, "above sea level", satellites, status, mode, map datum and
    # correction. Many cameras write these without a position.
    GPS_WITHOUT_PLACE = [0, 5, 8, 9, 10, 18, 30].freeze
    # A list with a higher number first, or with more fields, is no position. A
    # damaged file, or a careless program, can lead to anything, even the picture.
    LAST_GPS_FIELD = 31
    MAX_GPS_VALUE = 1000
    IPTC = 0x83BB
    # The Exif part, and the parts of raw files that hold more pictures.
    NESTED_IFDS = [0x8769, 0x014A].freeze
    MAKER_NOTE = 0x927C
    MAX_ENTRIES = 1000

    # Three patterns, because Ruby looks for one fixed text 25 times faster than
    # for a choice of them, and a raw file can be 100 MB.
    TIFF_STARTS = [/Exif\0\0\K(?:II|MM)/n, /II\*\0\x08\0\0\0/n, /MM\0\*\0\0\0\x08/n].freeze
    IPTC_BLOCK = /8BIM\x04\x04/n
    # City, sublocation, state, country, and the two content locations.
    IPTC_PLACES = [90, 92, 95, 100, 101, 26, 27].freeze

    # XMP, and the rest of a long one, which a JPEG keeps in blocks of its own.
    XMP_BLOCKS = [
      %r{<rdf:RDF.*?(?:</rdf:RDF|\z)}mn,
      %r{\Ahttp://ns\.adobe\.com/xmp/extension/.*}mn,
    ].freeze
    XMP_PLACES =
      "(?!xmlns:)[\\w-]+:(?:\\w*(?:GPS(?!(?:VersionID|Info)\\b)|Gps|Latitude|Longitude|Longtitude|Altitude)\\w*|City|State|Country|" \
        "CountryCode|CountryName|Location|LocationId|LocationName|ProvinceState|Sublocation|" \
        "WorldRegion|shotLocation)"
    XMP_ATTRIBUTE = /(?<![\w-])#{XMP_PLACES}\s*=\s*(?:"[^"<]{1,4000}"|'[^'<]{1,4000}')/n
    # An empty one has no end of its own, so the next one's end would be taken.
    XMP_ELEMENT = %r{<(#{XMP_PLACES})(?:\s[^>]{0,4000})?(?<!/)>(?!</).{0,4000}?</\1>}mn
    # The way videos write a position, as in "+51.4779-000.0015+045.000/".
    VIDEO_POSITION = %r{[+-]\d{1,6}\.\d{2,}[+-]\d{1,7}\.\d{2,}(?:[+-]\d+(?:\.\d+)?)?/}n
    # Older phones write it as numbers in a box named "loci".
    VIDEO_POSITION_BOX = /loci\0\0\0\0/n
    # How a video begins. In a photograph saved without compression, the picture
    # itself can look like the numbers above by chance.
    VIDEO_START = /\A.{4}(?:ftyp|moov|mdat|wide|free|skip|pnot)/mn
    # What stands before a text in a PNG, with its name. The packed ones first.
    PNG_PACKED_TEXT = {
      "zTXt" => /\A([^\0]*)\0\0/n,
      "iTXt" => /\A([^\0]*)\0\x01\0[^\0]*\0[^\0]*\0/n,
    }.freeze
    PNG_PLAIN_TEXT = {
      "tEXt" => /\A([^\0]*)\0/n,
      "iTXt" => /\A([^\0]*)\0\0\0[^\0]*\0[^\0]*\0/n,
    }.freeze
    # ImageMagick writes each detail as a text of its own, like
    # "exif:GPSLatitude".
    PNG_PLACE = /\A#{XMP_PLACES}\z/n
    # The name and length before a block that is written out in hexadecimal.
    PNG_WRITTEN_OUT = /\A\s*+[^\n]+\n\s*+\d+\n/n
    # Zip, and so Word, Excel and Pages files too.
    ARCHIVE = "PK\x03\x04".b.freeze

    # The file's bytes without the place, or the same bytes when there is
    # nothing to take out.
    def self.clean(bytes)
      original = bytes.b
      # An archive has a checksum of every file in it, so a change would break it.
      return original if original.start_with?(ARCHIVE)

      cleaned = original.dup
      kind = kind_of(original)
      return blank_places(cleaned) if kind.nil?

      blocks = public_send("#{kind}_blocks", original)
      blocks.each { |start, length| change_block(cleaned, start, length) { |b| blank_places(b) } }
      if cleaned != original
        # A camera that writes the place can write it a second time where only
        # its maker reads it, so those parts go as well.
        blocks.each do |start, length, for_makers|
          next blank(cleaned, start, length) if for_makers
          change_block(cleaned, start, length) { |b| blank_places(b, tags: [MAKER_NOTE]) }
        end
      end
      kind == :png ? put_png_together(cleaned, original) : cleaned
    end

    def self.kind_of(bytes)
      if bytes.start_with?("\xFF\xD8\xFF".b)
        :jpeg
      elsif bytes.start_with?("\x89PNG\r\n\x1A\n".b)
        :png
      elsif bytes.byteslice(0, 4) == "RIFF" && bytes.byteslice(8, 4) == "WEBP"
        :webp
      end
    end

    # The three below find the blocks that can hold details: where each starts,
    # its length, and whether only a camera's maker or a signature reads it.

    def self.jpeg_blocks(bytes)
      blocks = []
      position = 2
      while (position = bytes.index("\xFF".b, position))
        marker = bytes.getbyte(position + 1)
        case marker
        when nil, 0xD9, 0xDA
          break
        when 0xFF
          position += 1
          next
        when 0x00, 0x01, 0xD0..0xD8
          position += 2
          next
        end

        length = bytes.byteslice(position + 2, 2).unpack1("n")
        break if length.nil? || length < 2
        name = bytes.byteslice(position + 4, 20)
        if marker == 0xE1
          for_makers = !name.start_with?("Exif\0\0", "http://ns.adobe.com/")
          blocks << [position + 4, length - 2, for_makers]
        elsif marker == 0xED
          blocks << [position + 4, length - 2, false]
        elsif (0xE3..0xEF).cover?(marker) && marker != 0xEE
          blocks << [position + 4, length - 2, true]
        end
        position += 2 + length
      end

      # What follows the end is another picture, like a camera's preview.
      finish = position && bytes.index("\xFF\xD9".b, position)
      blocks << [finish + 2, bytes.bytesize - finish - 2, false] if finish
      # Or the short video of a phone's moving photograph.
      video = finish && bytes.index("ftyp".b, finish + 6)
      blocks << [video - 4, bytes.bytesize - video + 4, false] if video
      blocks
    end

    def self.png_blocks(bytes)
      each_png_chunk(bytes).filter_map do |start, length, type|
        [start + 8, length, type == "caBX"] if %w[tEXt iTXt eXIf caBX].include?(type)
      end
    end

    def self.webp_blocks(bytes)
      blocks = []
      position = 12
      while (type, length = bytes.byteslice(position, 8)&.unpack("a4V")) && length
        blocks << [position + 8, length, type == "C2PA"] if ["EXIF", "XMP ", "C2PA"].include?(type)
        position += 8 + length + length % 2
      end
      blocks
    end

    def self.each_png_chunk(bytes)
      return enum_for(:each_png_chunk, bytes) if !block_given?
      position = 8
      while (length, type = bytes.byteslice(position, 8)&.unpack("Na4")) && length
        yield position, length, type
        position += length + 12
      end
    end

    # The PNG with its texts cleaned as well, and the checksums of the changed
    # blocks right again.
    def self.put_png_together(bytes, original)
      out = bytes.byteslice(0, 8)
      finish = 8
      each_png_chunk(bytes) do |start, length, type|
        chunk = bytes.byteslice(start, length + 12)
        # Damaged, so the rest stays as it is.
        break if chunk.bytesize != length + 12
        finish = start + length + 12
        # The picture itself, which is never changed and can be large.
        next out << chunk if type == "IDAT"
        data = chunk.byteslice(8, length)
        text = clean_png_text(type, data)
        next if text.nil?
        if text != data || chunk != original.byteslice(start, length + 12)
          chunk = [text.bytesize].pack("N") + type + text + [Zlib.crc32(type + text)].pack("N")
        end
        out << chunk
        break if type == "IEND"
      end
      out << bytes.byteslice(finish..)
    end

    # The block without the place, or nil if the whole block goes.
    def self.clean_png_text(type, data)
      packed = PNG_PACKED_TEXT[type]&.match(data)
      found = packed || PNG_PLAIN_TEXT[type]&.match(data)
      return data if found.nil?
      name = found[1]
      return if name.match?(PNG_PLACE)

      text = found.post_match
      text = Zlib::Inflate.new.inflate(text) if packed
      cleaned = name.start_with?("Raw profile type") ? clean_written_out(text) : clean_text(text)
      return data if cleaned == text
      found[0] + (packed ? Zlib.deflate(cleaned) : cleaned)
    rescue Zlib::Error
      # Nobody can read it, so it can't be searched either.
      nil
    end

    def self.clean_written_out(text)
      start = text.match(PNG_WRITTEN_OUT)
      return text if start.nil?
      block = [start.post_match.delete("^0-9a-fA-F")].pack("H*")
      cleaned = clean_text(block)
      return text if cleaned == block
      digits = StringIO.new(cleaned.unpack1("H*"))
      # Line by line, so that the lines stay as long as they were.
      start[0] + start.post_match.gsub(/\h+/n) { |line| digits.read(line.size) }
    end

    def self.clean_text(text)
      cleaned = blank_places(text.dup)
      # IPTC can stand here without the usual start.
      blank_iptc(cleaned, 0, cleaned.bytesize)
      cleaned == text ? text : blank_places(cleaned, tags: [MAKER_NOTE])
    end

    # Hands over a copy of one block, so that a wrong number in a damaged one
    # can't reach the picture.
    def self.change_block(bytes, start, length)
      block = bytes.byteslice(start, length)
      return if block.nil?
      yield block
      bytes[start, block.bytesize] = block
    end

    # Overwrites the place wherever it stands, and the TIFF fields in `tags`.
    # The length never changes.
    def self.blank_places(bytes, tags: [])
      blank_tiff(bytes, 0, tags:) if bytes.match?(/\A(?:II|MM)/n)
      TIFF_STARTS.each do |pattern|
        each_match(bytes, pattern) do |start|
          # Canon's CR3 keeps the position in a block of its own.
          gps = start >= 4 && bytes.byteslice(start - 4, 4) == "CMT4"
          blank_tiff(bytes, start, tags:, gps:)
        end
      end
      each_match(bytes, IPTC_BLOCK) do |start|
        name_length = bytes.getbyte(start + 6) || 0
        data = start + 7 + name_length + (name_length.even? ? 1 : 0)
        length = bytes.byteslice(data, 4)&.unpack1("N")
        blank_iptc(bytes, data + 4, length) if length
      end
      XMP_BLOCKS.each do |pattern|
        each_match(bytes, pattern) do |start, length|
          bytes[start, length] = bytes
            .byteslice(start, length)
            .gsub(XMP_ATTRIBUTE) { |place| " " * place.bytesize }
            .gsub(XMP_ELEMENT) { |place| " " * place.bytesize }
        end
      end
      return bytes if !bytes.match?(VIDEO_START)
      each_match(bytes, VIDEO_POSITION) { |start, length| blank(bytes, start, length, " ") }
      each_match(bytes, VIDEO_POSITION_BOX) do |start|
        size = start >= 4 ? bytes.byteslice(start - 4, 4).unpack1("N") : 0
        blank(bytes, start + 8, size - 12)
      end
      bytes
    end

    def self.each_match(bytes, pattern)
      position = 0
      while (start = bytes.index(pattern, position))
        length = Regexp.last_match.end(0) - start
        yield start, length
        position = start + length
      end
    end

    def self.blank(bytes, start, length, with = "\0")
      return if start < 0 || length <= 0 || start + length > bytes.bytesize
      bytes[start, length] = with * length
    end

    def self.blank_tiff(bytes, base, tags:, gps: false)
      little = bytes.byteslice(base, 2) == "II"
      short, long = little ? %w[v V] : %w[n N]
      first = bytes.byteslice(base + 4, 4)&.unpack1(long)
      waiting = [[first, gps]]
      seen = Set.new
      # The start of the block, and the lists found so far.
      lists = [[base, base + 8]]

      while (offset, is_gps = waiting.shift)
        next if offset.nil? || offset == 0 || !seen.add?(offset)
        ifd = base + offset
        count = bytes.byteslice(ifd, 2)&.unpack1(short)
        next if count.nil? || count > MAX_ENTRIES || ifd + 2 + count * 12 > bytes.bytesize
        finish = ifd + 2 + count * 12
        next if is_gps && without_place?(bytes, ifd + 2, count, short)
        next if is_gps && reaches?(lists, ifd, finish)
        lists << [ifd, finish]

        count.times do |index|
          entry = ifd + 2 + index * 12
          tag, type, amount = bytes.byteslice(entry, 8).unpack("#{short}2#{long}")
          size = (TYPE_SIZES[type] || 1) * amount
          value = bytes.byteslice(entry + 8, 4).unpack1(long)
          data = size > 4 ? base + value : entry + 8

          if is_gps || tags.include?(tag)
            # A wrong number can lead to another list, like the one with the mark that
            # turns the picture.
            next if size > 4 && reaches?(lists, data, data + size)
            next if is_gps && size > MAX_GPS_VALUE
            blank(bytes, data, size)
          elsif tag == GPS_IFD
            waiting << [value, true]
          elsif tag == IPTC
            blank_iptc(bytes, data, size)
          elsif NESTED_IFDS.include?(tag)
            inside = size > 4 ? bytes.byteslice(data, [size, 400].min)&.unpack("#{long}*") : [value]
            waiting.concat(Array(inside).map { |place| [place, false] })
          end
        end

        if is_gps
          # A list with nothing on it.
          blank(bytes, ifd, 2 + count * 12)
        else
          waiting << [bytes.byteslice(ifd + 2 + count * 12, 4)&.unpack1(long), false]
        end
      end
    end

    def self.reaches?(lists, from, to)
      lists.any? { |start, finish| from < finish && to > start }
    end

    def self.without_place?(bytes, start, count, short)
      return true if count > LAST_GPS_FIELD + 2
      numbers = count.times.map { |i| bytes.byteslice(start + i * 12, 2).unpack1(short) }
      (numbers - GPS_WITHOUT_PLACE).empty? || numbers.first > LAST_GPS_FIELD
    end

    def self.blank_iptc(bytes, start, length)
      finish = [start + length, bytes.bytesize].min
      while start + 5 <= finish && bytes.getbyte(start) == 0x1C
        record, number, size = bytes.byteslice(start + 1, 4).unpack("CCn")
        break if start + 5 + size > finish
        blank(bytes, start + 5, size, " ") if record == 2 && IPTC_PLACES.include?(number)
        start += 5 + size
      end
    end

    private_class_method :kind_of,
                         :each_png_chunk,
                         :put_png_together,
                         :clean_png_text,
                         :clean_written_out,
                         :clean_text,
                         :change_block,
                         :blank_places,
                         :each_match,
                         :blank,
                         :blank_tiff,
                         :reaches?,
                         :without_place?,
                         :blank_iptc
  end
end
