# Reports store the period and the section toggles, never rendered output:
# charts re-render from the database when the report is opened (SPEC §3.11).
class Report < ApplicationRecord
  SECTIONS = [
    { key: "ident",  title: "My details",     note: "Your name, date of birth and the period these numbers cover." },
    { key: "agp",    title: "Glucose profile", note: "One average day, drawn from every day in the period." },
    { key: "basics", title: "Diary",          note: "Each day of the period as a small chart, laid out by weekday." },
    { key: "daily",  title: "Daily charts",   note: "One page per day: glucose, bolus and basal, hour by hour." },
    { key: "trends", title: "Patterns",       note: "What stands out, and how the period compares." },
    { key: "visit",  title: "My questions",   note: "The list from Appointments, ready to hand over." }
  ].freeze

  SECTION_KEYS = SECTIONS.map { it[:key] }.freeze

  PRESETS = {
    "clinic" => { "ident" => true,  "agp" => true, "basics" => false, "daily" => false, "trends" => true, "visit" => true },
    "me"     => { "ident" => false, "agp" => true, "basics" => true,  "daily" => true,  "trends" => true, "visit" => false }
  }.freeze

  PRESET_TITLES = { "clinic" => "Clinic visit summary", "me" => "My full record" }.freeze

  # "Daily charts" is only offered for short periods — a 90-day report with a
  # page per day is not a document anyone reads (SPEC §8.7).
  DAILY_MAX_DAYS = 31

  encrypts :questions_snapshot

  # One question as the report froze it. A question already ticked off prints
  # ticked, so someone holding the paper in the room can see what they have
  # already covered rather than being invited to ask it again.
  Ask = Struct.new(:text, :done, keyword_init: true)

  validates :title, presence: true
  validates :period_start, :period_end, presence: true
  validate  :at_least_one_section

  scope :newest_first, -> { order(created_at: :desc) }

  def self.preset_for(sections)
    PRESETS.find { |_, toggles| toggles == normalize(sections) }&.first || "custom"
  end

  def self.normalize(sections)
    SECTION_KEYS.index_with { |key| ActiveModel::Type::Boolean.new.cast(sections[key]) ? true : false }
  end

  def self.title_for(sections)
    preset = preset_for(sections)
    return PRESET_TITLES[preset] if PRESET_TITLES.key?(preset)
    on = SECTIONS.select { normalize(sections)[it[:key]] }.map { it[:title] }
    on.any? ? on.to_sentence : "Report"
  end

  def toggles = self.class.normalize(sections || {})

  def on?(key) = toggles[key.to_s]

  def window = Window.new(start_date: period_start, days: days, today: Current.today)

  def days = (period_end - period_start).to_i + 1

  def question_lines
    frozen_asks.filter_map do |ask|
      text = ask[:text].to_s.strip
      Ask.new(text: text, done: ask[:done]) if text.present?
    end
  end

  private

  # Two shapes. Reports made from Appointments 2.0 onward freeze JSON carrying
  # each question's ticked state; older ones stored one bare line per question,
  # which reads back as nothing ticked — which is what those reports showed.
  def frozen_asks
    raw = questions_snapshot.to_s
    return [] if raw.blank?

    parsed = begin
      JSON.parse(raw)
    rescue JSON::ParserError
      nil
    end

    return parsed.map { { text: it["text"], done: it["done"] == true } } if parsed.is_a?(Array)
    raw.lines.map { { text: it, done: false } }
  end

  def at_least_one_section
    errors.add(:sections, "need at least one section") if toggles.values.none?
  end
end
