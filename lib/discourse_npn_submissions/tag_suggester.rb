# frozen_string_literal: true

module DiscourseNpnSubmissions
  # Suggests descriptive tags for a submitted photograph by showing it to a
  # vision-capable LLM configured in Discourse AI. Suggestions are limited to
  # tags that already exist (the descriptive tag group when one is set, else
  # the forum's most-used tags), so the model can never invent a tag. The form
  # only offers them; the member decides which to apply.
  module TagSuggester
    class Unavailable < StandardError
    end

    FEATURE_NAME = "npn_tag_suggestions"

    # Without a descriptive tag group, offer the model this many of the
    # forum's most-used tags. Keeps the prompt small and the vocabulary to
    # tags members actually use.
    MAX_UNCONSTRAINED_CANDIDATES = 150

    module_function

    def enabled?
      SiteSetting.npn_submissions_ai_tag_suggestions_enabled
    end

    # Discourse AI ships with core but may be switched off, or have no model
    # that can see images.
    def available?
      enabled? && llm_model.present?
    end

    def llm_model
      return nil unless defined?(::LlmModel) && defined?(::DiscourseAi::Completions::Llm)
      if SiteSetting.respond_to?(:discourse_ai_enabled) && !SiteSetting.discourse_ai_enabled
        return nil
      end

      id = SiteSetting.npn_submissions_ai_tag_suggestions_llm_model_id.to_i
      if id.zero? && SiteSetting.respond_to?(:ai_default_llm_model)
        id = SiteSetting.ai_default_llm_model.to_i
      end
      return nil if id.zero?

      model = ::LlmModel.find_by(id: id)
      return nil if model.nil? || !sees_images?(model)
      model
    end

    def sees_images?(model)
      if model.respond_to?(:agent_image_capable?)
        model.agent_image_capable?
      elsif model.respond_to?(:vision_enabled?)
        model.vision_enabled?
      else
        false
      end
    end

    def max_suggestions
      SiteSetting.npn_submissions_ai_tag_suggestions_max.to_i.clamp(1, 10)
    end

    # Tags the model may choose from. Tags the server adds on its own (weekly
    # challenge, project) are left out, since the member never picks them.
    def candidate_tags
      names =
        if Policy.descriptive_tags_constrained?
          Policy.allowed_descriptive_tag_names
        else
          ::Tag
            .where("public_topic_count > 0")
            .order(public_topic_count: :desc)
            .limit(MAX_UNCONSTRAINED_CANDIDATES)
            .pluck(:name)
        end

      excluded =
        [
          SiteSetting.npn_submissions_weekly_challenge_tag,
          SiteSetting.npn_submissions_project_tag,
          SiteSetting.npn_submissions_project_fallback_tag,
        ].map { |name| name.to_s.strip.downcase }.reject(&:blank?)

      names.reject { |name| excluded.include?(name.downcase) }.sort
    end

    # Returns an array of existing tag names (possibly empty).
    def suggest(user:, upload:)
      model = llm_model
      raise Unavailable if model.nil?

      candidates = candidate_tags
      return [] if candidates.empty?

      prompt =
        ::DiscourseAi::Completions::Prompt.new(
          system_prompt(candidates),
          messages: [
            {
              type: :user,
              content: [
                "Which of the allowed tags describe this photograph?",
                { upload_id: upload.id },
              ],
            },
          ],
        )

      response =
        ::DiscourseAi::Completions::Llm.proxy(model).generate(
          prompt,
          user: user,
          feature_name: FEATURE_NAME,
          max_tokens: 300,
        )

      parse(response_text(response), candidates)
    end

    def system_prompt(candidates)
      <<~PROMPT
        You help nature photographers tag a photograph they are posting for critique.
        Look at the photograph and choose the tags from the allowed list that clearly describe it: its main subject, its genre, and whether it is black and white.
        Choose at most #{max_suggestions} tags, most important first. Only choose a tag you are confident about. Never invent a tag that is not on the list.
        Reply with a JSON array of tag names and nothing else, for example ["landscape", "mountains"]. Reply [] if none fit.

        Allowed tags:
        #{candidates.join("\n")}
      PROMPT
    end

    def response_text(response)
      case response
      when String
        response
      when Array
        response.select { |part| part.is_a?(String) }.join
      else
        response.respond_to?(:to_str) ? response.to_str : ""
      end
    end

    # Pulls tag names out of the reply and keeps only allowed ones, in the
    # model's order, matched case-insensitively and returned with the tag's
    # real spelling. Tolerates a reply that is a bare list rather than JSON.
    def parse(text, candidates)
      text = text.to_s
      names =
        begin
          json = text[/\[.*\]/m]
          parsed = json ? JSON.parse(json) : nil
          parsed.is_a?(Array) ? parsed : nil
        rescue JSON::ParserError
          nil
        end
      names ||= text.split(/[\n,]/)

      by_lowercase = candidates.index_by(&:downcase)
      names
        .map { |name| name.to_s.strip.delete_prefix("#").delete('"').strip.downcase }
        .filter_map { |name| by_lowercase[name] }
        .uniq
        .first(max_suggestions)
    end
  end
end
