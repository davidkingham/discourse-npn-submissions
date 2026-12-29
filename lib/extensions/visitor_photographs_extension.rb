# frozen_string_literal: true

module DiscourseNpnSubmissions
  # The help page promises that full-size photographs are for members only, and
  # the lists only ever draw smaller copies. But Discourse names the original
  # file in the data of every topic list, and on the pages it makes for search
  # engines. Here, whoever can't read a locked topic (see LockedPosts) is given
  # copies of at most LARGEST pixels a side instead.
  #
  # It doesn't lock the files. The address of an original still opens for anyone
  # who has it, and can be worked out from the address of a copy.
  module VisitorPhotographs
    # What the main site shows when a photograph is pressed. The forum's own
    # lists need 800, which is 400 on a sharp screen.
    LARGEST = 1200

    # The three kinds of address of a photograph: the original, a copy with its
    # width and height, and the short one that leads to the original
    ADDRESS =
      %r{
      [^"'\s,()<>]*
      (?:
        /original/\d+X/[^"'\s,()<>]*?(?<original>\h{40}) |
        /optimized/\d+X/[^"'\s,()<>]*?(?<copied>\h{40})_\d+_(?<width>\d+)x(?<height>\d+) |
        /uploads/short-url/(?<short>[a-zA-Z0-9]+)
      )
      [^"'\s,()<>]*
    }x

    module_function

    def only?(guardian, topic)
      SiteSetting.npn_submissions_guard_full_size_photographs &&
        LockedPosts.locked?(guardian, topic)
    end

    def fits?(width, height)
      (1..LARGEST).cover?(width.to_i) && (1..LARGEST).cover?(height.to_i)
    end

    # The address of the largest copy that fits, or of the photograph itself if it
    # is that small and has no copy. Otherwise nil: copies are still to be made.
    def url(upload)
      copy =
        upload
          .optimized_images
          .select { |image| image.url.present? && fits?(image.width, image.height) }
          .max_by { |image| image.width * image.height }
      # `upload.width` would download a file whose size isn't known
      small = fits?(upload.read_attribute(:width), upload.read_attribute(:height))
      url = copy&.url || (upload.url if small)
      ::UrlHelper.cook_url(url, secure: upload.secure?, local: true) if url
    end

    # A post's HTML with the addresses of large files exchanged, or taken out if
    # there is no copy that fits. Other files, like a PDF, stay.
    def in_html(html)
      sha1 = ->(match) do
        match[:original] || match[:copied] || ::Upload.sha1_from_base62_encoded(match[:short])
      end
      sha1s = html.to_enum(:scan, ADDRESS).map { sha1.call($~) }
      return html if sha1s.empty?

      urls =
        ::Upload
          .where(sha1: sha1s.uniq)
          .includes(:optimized_images)
          .select { |upload| FileHelper.is_supported_image?(upload.original_filename) }
          .to_h { |upload| [upload.sha1, url(upload).to_s] }
      html
        .gsub(ADDRESS) do |address|
          fits?($~[:width], $~[:height]) ? address : urls.fetch(sha1.call($~), address)
        end
        .gsub(/ data-(?:base62-sha1|download-href)="[^"]*"/, "")
    end

    # Exchanges the addresses in posts for a reader without access. In memory only.
    def shrink(posts)
      posts.each do |post|
        next if post.npn_smaller_photograph

        post.npn_smaller_photograph = true
        post.readonly!
        post.cooked = in_html(post.cooked)
        # what the author typed: a photograph is `upload://` and the original's name
        post.raw = in_html(post.raw).gsub(%r{upload://[^\s"'()<>\[\]]+}, "")
      end
    end
  end

  module VisitorPhotographsExtension
    module Topic
      attr_accessor :npn_smaller_photograph

      # `npn_photograph_only` is LockedPosts' mark for feeds and summary emails
      def npn_smaller_photograph?
        SiteSetting.npn_submissions_guard_full_size_photographs &&
          (npn_smaller_photograph || npn_photograph_only)
      end

      def image_url(...)
        url = super
        return url if url.nil? || image_upload.nil? || !npn_smaller_photograph?
        url.include?("/original/") ? VisitorPhotographs.url(image_upload) : url
      end

      # The first entry stands for the original. The lists read the photograph's
      # shape from it, so it keeps its width and height and gets a copy's address.
      # Without any copy there is no picture until Discourse's job has made them,
      # which the call to `super` asks for.
      def thumbnail_info(...)
        sizes = super
        return sizes if sizes.blank? || !npn_smaller_photograph?

        original, copies = sizes.partition { |size| size[:max_width].nil? }
        copies.select! { |size| VisitorPhotographs.fits?(size[:width], size[:height]) }
        url = copies.dig(0, :url) || VisitorPhotographs.url(image_upload)
        original.map { |size| size.merge(url:) } + copies if url
      end
    end

    # Every topic list, also the suggested topics under a topic
    module ListableTopicSerializer
      def image_url
        object.npn_smaller_photograph = VisitorPhotographs.only?(scope, object)
        super
      end

      def thumbnails
        object.npn_smaller_photograph = VisitorPhotographs.only?(scope, object)
        super
      end
    end

    # discourse-search-thumbnails adds the photographs of each post to the results
    # of a search. A photograph can be there as the original, also when it isn't
    # small: Discourse shows that in a post if a copy would make a larger file.
    module SearchPostSerializer
      def image_search_data
        data = super
        return data if data.blank? || !VisitorPhotographs.only?(scope, object.topic)
        # nothing else passes, so a change in that plugin can't let originals out
        listed = Array(data[:urls])
        urls = VisitorPhotographs.in_html(listed.join(" ")).split
        { urls:, total: data[:total].to_i - listed.size + urls.size }
      end
    end

    module Post
      attr_accessor :npn_smaller_photograph

      def image_url
        return super if !npn_smaller_photograph || image_upload.nil?
        VisitorPhotographs.url(image_upload)
      end
    end

    # What a locked topic still shows: the page that a search engine gets, and the
    # preview (see TopicPreview) as a page, feed, embed or data
    module TopicView
      def posts
        npn_smaller_photographs(super)
      end

      def recent_posts
        npn_smaller_photographs(super)
      end

      private

      def npn_smaller_photographs(posts)
        VisitorPhotographs.shrink(posts) if VisitorPhotographs.only?(@guardian, @topic)
        posts
      end
    end

    module TopicsController
      private

      def perform_show_response
        if VisitorPhotographs.only?(guardian, @topic_view.topic)
          @topic_view.topic.npn_smaller_photograph = true
        end
        super
      end
    end

    # The first posts that the latest posts show with previews on
    module LatestPostsQuery
      def public_posts(...)
        reader = guardian
        super.extending do
          define_method(:records) do
            super().tap do |posts|
              locked = posts.select { |post| VisitorPhotographs.only?(reader, post.topic) }
              VisitorPhotographs.shrink(locked)
            end
          end
        end
      end
    end

    TARGETS = {
      "Topic" => Topic,
      "Post" => Post,
      "ListableTopicSerializer" => ListableTopicSerializer,
      "SearchPostSerializer" => SearchPostSerializer,
      "TopicView" => TopicView,
      "TopicsController" => TopicsController,
      "LatestPostsQuery" => LatestPostsQuery,
    }
  end
end
