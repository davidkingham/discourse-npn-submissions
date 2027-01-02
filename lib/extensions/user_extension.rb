# frozen_string_literal: true

module DiscourseNpnSubmissions
  # When an account is deleted, the copies of what its member sent go with it.
  #
  # This runs in the transaction of the deletion, so an error undoes both. It also
  # runs while the plugin is turned off, because the copies are still in the
  # database then. It has to run first: the member's email addresses are deleted
  # early on, and MemberAiRecords goes by them.
  module UserExtension
    # Merging two accounts deletes the first one, but its member is still there.
    attr_accessor :npn_merged

    def self.prepended(base)
      # Rails also runs this for a user that was never saved.
      base.before_destroy(prepend: true, if: :persisted?) do
        # These find the member's topics through the copies, so they go first.
        MemberAiRecords.delete_all(self) if !npn_merged
        MemberCopies.delete_all(id)
      end
    end
  end
end
