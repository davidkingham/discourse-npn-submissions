# frozen_string_literal: true

module DiscourseNpnSubmissions
  class DraftsController < ::ApplicationController
    requires_plugin DiscourseNpnSubmissions::PLUGIN_NAME

    before_action :ensure_logged_in
    before_action :ensure_can_submit

    def index
      render_serialized(DraftStore.list(current_user), SubmissionSerializer, root: "drafts")
    end

    def create
      save
    end

    def update
      save
    end

    def destroy
      DraftStore.destroy(current_user, params[:id])
      render json: success_json
    rescue ActiveRecord::RecordNotFound
      raise Discourse::NotFound
    end

    private

    def save
      raise Discourse::InvalidAccess unless Policy.own_form?(current_user, params[:user_id])

      draft =
        DraftStore.save(
          current_user,
          params[:id],
          draft_params,
          form_key: params[:form_key],
          seen_at: params[:seen_at],
        )
      render json: {
               submission: serialize_data(draft, SubmissionSerializer, root: false),
               # The form's words are in a draft of their own now, beside the one
               # it had open.
               kept_both:
                 draft.id != params[:id].to_i &&
                   DraftStore.list(current_user).exists?(id: params[:id]),
             }
    rescue ActiveRecord::RecordNotFound
      raise Discourse::NotFound
    end

    def ensure_can_submit
      raise Discourse::InvalidAccess unless Policy.can_submit?(current_user)
    end

    def draft_params
      permitted =
        params.permit(:submission_type, :critique_style, :title, :client_timezone, data: {})
      {
        submission_type: permitted[:submission_type],
        critique_style: permitted[:critique_style],
        title: permitted[:title],
        client_timezone: permitted[:client_timezone],
        data: permitted[:data]&.to_h,
      }.compact
    end
  end
end
