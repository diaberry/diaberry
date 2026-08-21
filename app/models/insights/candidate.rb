module Insights
  # One thing worth saying, in the app's own voice: a claim, a quiet detail,
  # and — where there is something to ask a clinic — the question already
  # written in the first person (PLAN §9).
  Candidate = Struct.new(:rule, :rank, :tone, :title, :body, :ask, :group, keyword_init: true) do
    def ask? = ask.present?
  end
end
