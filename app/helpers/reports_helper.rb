module ReportsHelper
  # The builder keeps its whole state in the URL: the window and which sections
  # are on.
  def builder_params(sections:)
    on = sections.select { |_, value| value }.keys.index_with { "1" }
    @window.to_params.merge(sections: on)
  end

  def report_section?(report, key) = report.on?(key)
end
