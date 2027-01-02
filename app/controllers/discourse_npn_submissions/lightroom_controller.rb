# frozen_string_literal: true

module DiscourseNpnSubmissions
  class LightroomController < ::ApplicationController
    requires_plugin DiscourseNpnSubmissions::PLUGIN_NAME

    # Lightroom itself asks these two, without a session.
    FROM_LIGHTROOM = %i[open deliver]

    skip_before_action :verify_authenticity_token,
                       :redirect_to_login_if_required,
                       only: FROM_LIGHTROOM
    skip_before_action :check_xhr, only: %i[open deliver photograph]

    before_action :limit_by_address, only: FROM_LIGHTROOM
    before_action :ensure_logged_in, except: FROM_LIGHTROOM
    before_action :ensure_allowed, except: FROM_LIGHTROOM

    # The form waits for a photograph.
    def wait
      RateLimiter.new(current_user, "npn-lightroom-wait", 10, 10.minutes).performed!
      raise Discourse::InvalidAccess unless LightroomHandoff.wait(current_user, params[:code])
      render json: success_json
    end

    def show
      state = own_state
      render json: {
               arrived: state[:arrived],
               title: state[:title],
               keywords: state[:keywords] || [],
             }
    end

    def photograph
      own_state
      file = LightroomHandoff.photograph(params[:code])
      raise Discourse::NotFound unless file
      response.headers["Cache-Control"] = "no-store"
      send_data file, type: "image/jpeg", disposition: "attachment", filename: "lightroom.jpg"
    end

    def finish
      own_state
      LightroomHandoff.finish(params[:code])
      head :no_content
    end

    def open
      render json: { open: LightroomHandoff.open?(params[:code]) }
    end

    def deliver
      file = params[:file]
      unless file.is_a?(ActionDispatch::Http::UploadedFile)
        raise Discourse::InvalidParameters, :file
      end

      taken =
        LightroomHandoff.deliver(
          params[:code],
          file.tempfile,
          title: params[:title],
          keywords: params[:keywords],
        )
      return render(json: failed_json, status: :unprocessable_entity) unless taken
      render json: success_json
    end

    private

    def own_state
      LightroomHandoff.for_user(current_user, params[:code]) || raise(Discourse::NotFound)
    end

    def ensure_allowed
      raise Discourse::InvalidAccess unless LightroomHandoff.allowed?(current_user)
    end

    def limit_by_address
      RateLimiter.new(nil, "npn-lightroom-#{request.remote_ip}", 60, 1.minute).performed!
    end
  end
end
