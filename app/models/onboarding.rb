module Onboarding
  # Every line of copy the wizard shows, kept in one place.
  COPY = {
    "name" => {
      title: "What is your name?",
      blurb: "So your reports have your name on them."
    },
    "photo" => {
      title: "Make Diaberry yours.",
      blurb: "Add a photo if you like. It only shows on your own screen."
    },
    "dob" => {
      title: "When were you born?",
      blurb: "We will put it on your clinic reports, so you do not have to remember it next time."
    },
    "diagnosed" => {
      title: "When were you diagnosed?",
      blurb: "We will put it on your clinic reports too. A rough date is fine."
    },
    "units" => {
      title: "How do you read your glucose?",
      blurb: "Pick the one your meter shows."
    },
    "target" => {
      title: "What is your range?",
      blurb: "The numbers your nurse told you to stay between. You can change them later."
    },
    "nightscout" => {
      title: "Where are your readings?",
      blurb: "If you use Nightscout, paste the link and we will fetch them."
    },
    "done" => {
      title: "All done.",
      blurb: "Your last three months are on their way in."
    }
  }.freeze
end
