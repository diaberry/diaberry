module ReportsHelper
  # The builder keeps its whole state in the URL: the window, which sections are
  # on, and whether the list of them is open. Every link in the builder carries
  # all three, because each one is a navigation of the builder's own frame and
  # the frame's URL is the only place that state lives (SPEC §8.7).
  #
  # `open` is explicit rather than inferred. It used to be `@preset == "custom"`,
  # so turning a section back on until the set matched a preset again closed the
  # panel under the hand that was using it (a user report).
  def builder_params(sections:, open: @open)
    on = sections.select { |_, value| value }.keys.index_with { "1" }
    @window.to_params.merge(sections: on, open: open ? "1" : "0")
  end
end
