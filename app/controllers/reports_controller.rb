class ReportsController < ApplicationController
  before_action :load_window
  before_action :load_period
  before_action :load_report, only: [ :show, :destroy ]

  # The builder and the list of reports already made live on the same screen
  # (SPEC §8.7). `new` is the same screen, reached from Appointments with the
  # visit section already on.
  def index
    @sections = requested_sections
    @preset = Report.preset_for(@sections)
    @made = Report.newest_first.to_a
    @daily_allowed = daily_allowed?
    render :index
  end
  alias new index

  def create
    sections = Report.normalize(requested_sections)
    sections["daily"] = false unless daily_allowed?

    report = Report.new(
      title: Report.title_for(sections),
      preset: Report.preset_for(sections),
      sections: sections,
      period_start: @window.start_date,
      period_end: @window.end_date,
      questions_snapshot: Question.ordered.map { { text: it.text, done: it.done } }.to_json
    )

    if report.save
      redirect_to report_path(report)
    else
      @sections = sections
      @preset = "custom"
      @made = Report.newest_first.to_a
      @daily_allowed = daily_allowed?
      flash.now[:alert] = report.errors.full_messages.first
      render :index, status: :unprocessable_entity
    end
  end

  def show
    @document = Reports::Document.new(@report, user: Current.user)
  end

  def destroy
    @report.destroy!
    redirect_to reports_path, notice: "That report is gone."
  end

  private

  def load_report = @report = Report.find(params[:id])

  # Absent params mean the clinic preset, which is what most people want.
  def requested_sections
    return Report::PRESETS.fetch("clinic").dup if params[:sections].blank? && params[:visit].blank?

    # ?sections[]=x arrives as an Array, whose [] takes integers — anything
    # that is not the expected hash counts as nothing toggled.
    given = params[:sections].is_a?(ActionController::Parameters) ? params[:sections] : {}
    sections = Report::SECTION_KEYS.index_with { given[it].present? }
    sections["visit"] = true if params[:visit].present?
    sections = Report::PRESETS.fetch("clinic").merge("visit" => true) if sections.values.none?
    sections
  end

  # A report with a page per day is not a document anyone reads at 90 days.
  def daily_allowed? = @window.length <= Report::DAILY_MAX_DAYS
end
