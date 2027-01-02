# frozen_string_literal: true

module DiscourseNpnSubmissions
  # Every request of the spam check goes through one of these two. They let it through
  # only with the text from SpamCheckMessage.
  #
  # Other AI features use them too, so these take whatever arguments Discourse gives.
  module SpamCheckExtension
    # Also "spam_detection_test", the test that staff can run.
    FEATURE = "spam_detection"

    def self.verify!(text, options)
      SpamCheckMessage.verify!(text) if options[:feature_name].to_s.start_with?(FEATURE)
    end

    module Llm
      def generate(*args, **options)
        SpamCheckExtension.verify!(args.first, options)
        super
      end
    end

    module DecisionModel
      def decide(*args, **options)
        SpamCheckExtension.verify!(args.first, options)
        super
      end
    end

    TARGETS = { "DiscourseAi::Completions::Llm" => Llm, "DecisionModel" => DecisionModel }
  end
end
