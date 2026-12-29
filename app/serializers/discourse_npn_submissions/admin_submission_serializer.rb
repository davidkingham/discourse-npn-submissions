# frozen_string_literal: true

module DiscourseNpnSubmissions
  class AdminSubmissionSerializer < SubmissionSerializer
    attributes :user_id, :username, :project_method

    # For the member's form only.
    def include_missing_files?
      false
    end

    def username
      object.user&.username
    end

    # Project submission method (images / pdf / url); blank for other types.
    # Named project_method rather than `method` so it doesn't shadow Ruby's
    # Object#method — a zero-arg override breaks any `serializer.method(:x)` call.
    def project_method
      object.project_method
    end
  end
end
