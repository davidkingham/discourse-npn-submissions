# frozen_string_literal: true

module DiscourseNpnSubmissions
  # What the forms keep of a member besides their posts: the drafts, the copy of
  # everything they posted, and the fields that were copied from it to the topic.
  #
  # Posts are never touched: a critique can't be lost here.
  module MemberCopies
    # The photographs of a topic and, for a project, their captions. What kind of
    # topic it is stays, and so does the schema number, which
    # discourse-npn-revised-critique also writes. That plugin deletes the revisions.
    TOPIC_FIELDS =
      (Editor::IMAGE_METADATA_KEYS - [TopicMetadata::CRITIQUE_IMAGE_VERSION_SCHEMA_KEY]).freeze

    module_function

    # Discourse deletes the files itself, once nothing else uses them.
    def delete_all(user_id)
      TopicCustomField.where(topic_id: topic_ids(user_id), name: TOPIC_FIELDS).delete_all
      Submission.where(user_id: user_id).find_each(&:destroy!)
    end

    def reassign(from_id, to_id)
      Submission.where(user_id: from_id).update_all(user_id: to_id)
    end

    # The topics that a member started with a form. The topic itself can belong to
    # someone else by now: NPN's staff give an emptied first post to an account of
    # their own before they delete the member's, so that the critiques stay.
    def topic_ids(user_id)
      Submission.where(user_id: user_id).where.not(topic_id: nil).distinct.pluck(:topic_id)
    end
  end
end
