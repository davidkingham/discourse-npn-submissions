const PHOTOGRAPH = {
  id: 7,
  url: "/images/avatar.png",
  original_filename: "frosted-reeds.png",
};
const IMAGE = {
  submission_type: "image",
  critique_style: "standard",
  images: [PHOTOGRAPH],
  data: {
    feedback_focus: "both",
    tags: ["reeds"],
    fields: { feedback_requested: "Is the frost too bright?" },
  },
};

// Each form with a draft that is ready to be submitted.
export const FORMS = {
  help: {
    submission_type: "help",
    data: { fields: { description: "The page is frozen." } },
  },
  introduction: {
    submission_type: "introduction",
    data: { fields: { about: "I photograph frost." } },
  },
  new_member_image: {
    submission_type: "new_member_image",
    images: [PHOTOGRAPH],
  },
  project: {
    submission_type: "project",
    representative_image: PHOTOGRAPH,
    data: {
      method: "url",
      link_url: "https://example.com/reeds",
      feedback_types: ["cohesion"],
      tags: ["reeds"],
      fields: {
        project_description: "A winter of reeds.",
        creative_direction: "Quiet.",
        feedback_requested: "Does it hold together?",
        project_intent: "book",
      },
    },
  },
  "image&form=classic": IMAGE,
  "image&form=new": IMAGE,
};
