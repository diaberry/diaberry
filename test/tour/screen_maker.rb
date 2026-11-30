require "nokogiri"

# Draws one real screen over the example week and turns it into what the tour
# keeps of it (SPEC §8.13): the inside of the page's shell, with a `data-tour`
# name on whatever the cursor will need, and nothing that moves or asks the
# server for anything.
#
# It reads what the app answers; it does not reach into the app. A screen is
# whatever the real controller made of the real view, which is the point: the
# copy cannot say anything the screen would not.
class ScreenMaker
  class MissingHook < StandardError; end

  # What the app's own page carries that has no place in a copy that plays: the
  # poller that refreshes it every minute.
  LEFT_OUT = [ "[data-controller~='live-refresh']" ].freeze

  def initialize(session)
    @session = session
  end

  # `path` is where the real app draws it; `name` is what the tour calls it. A
  # screen that is the app's answer to something done (a change saved) has a
  # proc for a path: it does the thing, through the app's own requests, and the
  # page it ends on is the screen. What it did is undone, in the database, before
  # anything else is drawn.
  def make(name, path)
    body = draw(path)
    shell = Nokogiri::HTML5(body).at_css("div.shell")
    raise "#{path} has no shell to keep" if shell.nil?

    LEFT_OUT.each { |selector| shell.css(selector).each(&:remove) }
    fill_lazy_frames(shell)
    label_the_example(shell, name)
    add_templates(shell, name)
    mark_hooks(shell, name)

    html = shell.to_html.gsub(/\n[ \t]*\n(?:[ \t]*\n)+/, "\n\n").strip + "\n"
    # The copy is served as a view, so a tag that ERB would read is a bug in the
    # copy and not something to escape quietly.
    raise "#{path} draws text ERB would read" if html.include?("<%")

    html
  end

  private

  def draw(path)
    unless path.respond_to?(:call)
      @session.get path
      raise "#{path} answered #{@session.response.status}" unless @session.response.successful?

      return @session.response.body
    end

    body = nil
    ActiveRecord::Base.transaction(requires_new: true) do
      path.call(@session)
      raise "the screen ended on a #{@session.response.status}" unless @session.response.successful?

      body = @session.response.body
      raise ActiveRecord::Rollback
    end
    body
  end

  # A frame that loads itself when it is opened (Therapy's calendar, which stays
  # out of the way of a half-typed change) would ask the server from a page that
  # may not: its own answer is put in it, and it is told to wait for nothing.
  def fill_lazy_frames(shell)
    shell.css("turbo-frame[src]").each do |frame|
      @session.get frame["src"]
      raise "#{frame["src"]} answered #{@session.response.status}" unless @session.response.successful?

      inner = Nokogiri::HTML5(@session.response.body).at_css("turbo-frame##{frame["id"]}")
      raise MissingHook, "#{frame["src"]} has no frame called #{frame["id"]}" if inner.nil?

      frame.inner_html = inner.inner_html
      frame.remove_attribute("src")
    end
  end

  # The one thing a copy has that its screen does not: the label that says it is
  # an example. It goes in the header's right-hand column, beside the avatar, and
  # in the flow of it, so that it sits on the same line as the avatar and the
  # period pill and is the pill's own height without a number in a stylesheet
  # that would have to follow it. Its words are the app's (`tour.example`),
  # drawn here and kept honest by the staleness test like everything else on a
  # copy.
  def label_the_example(shell, name)
    right = shell.at_css(".app-header__right")
    raise MissingHook, "#{name}: no header to put the example label in" if right.nil?

    label = Nokogiri::XML::Node.new("span", shell.document)
    label["class"] = "tour-badge"
    label["title"] = I18n.t("tour.example_hint")
    text = Nokogiri::XML::Node.new("span", shell.document)
    text["class"] = "tour-badge__text"
    text.content = I18n.t("tour.example")
    label.add_child(text)
    right.children.first ? right.children.first.add_previous_sibling(label) : right.add_child(label)
  end

  # What the example copies instead of inventing (SPEC §8.13): a `<template>`
  # holding one real piece of the app's own page, the words that change left as
  # `__TOUR_…__`. Hooks are marked after, so the pieces carry them too.
  def add_templates(shell, name)
    Tour::Screens::TEMPLATES.fetch(name, []).each do |template|
      body =
        case template
        when "tag-block" then tag_block(shell, name)
        when "period-month" then period_month(name)
        when "experiment-row" then started_run(name).fetch(:row)
        when "experiment-line" then started_run(name).fetch(:line)
        when "questions-added" then question_list(name, asked: false)
        when "questions-asked" then question_list(name, asked: true)
        else raise "#{name}: no way to draw the “#{template}” template"
        end

      shell.add_child(Nokogiri::HTML5.fragment(%(<template data-tour-template="#{template}">#{body}</template>)))
    end
  end

  # A day with a tag has two things an untagged one has not: its row of chips,
  # and the small picker the + opens. Both are copied from the first tagged day
  # on the page, down to one chip, with its tag, its weekday and its date left
  # for the example to fill in.
  def tag_block(shell, name)
    tags = shell.at_css(".day-cell .day-cell__tags")
    raise MissingHook, "#{name}: no tagged day to copy a tag’s markup from" if tags.nil?

    cell = tags.parent
    picker = cell.element_children.find { it["class"].to_s.split.include?("popover") }
    raise MissingHook, "#{name}: the tagged day has no picker to copy" if picker.nil?

    tag = tags.at_css(".tag-chip > span").text.strip
    title = cell.at_css(".day-cell__open")["aria-label"].split(",").first
    day = cell["data-day"]

    row = tags.dup
    row.css(".tag-chip").drop(1).each(&:remove)
    picker = picker.dup
    picker.css("[aria-pressed]").each { it["aria-pressed"] = "false" }

    (row.to_html.gsub(tag, "__TOUR_TAG__") + picker.to_html)
      .gsub(title, "__TOUR_TITLE__")
      .gsub(day, "__TOUR_DAY__")
  end

  # The period box with a month chosen: the app's own answer to pressing
  # "1 month", which is a different page of text (the preview line, the lit days
  # of the calendar) and not something to work out in a script.
  def period_month(name)
    @session.get "/diary?period=1&draft_length=30"
    raise "the period box answered #{@session.response.status}" unless @session.response.successful?

    frame = Nokogiri::HTML5(@session.response.body).at_css("turbo-frame#period-dialog")
    raise MissingHook, "#{name}: the period box has no frame to copy" if frame.nil?

    frame.inner_html
  end

  # What the app draws when a run starts, as it draws it: one is started through
  # the card's own request, the page that answers is read, and the run is taken
  # away again, so that no screen is drawn with it. The row is the new run's, with
  # the words it was started with left for the example to fill in; the line is
  # the one that rides in above the card. A run has an id, which only the
  # database knows, so it is made a name the copy can have more than one of.
  def started_run(name)
    @session.post "/experiments", params: { length: 14, experiment: { text: "__TOUR_TEXT__", window: "all", days: 14, source: "manual" } }
    @session.follow_redirect!

    run = Experiment.order(:id).last
    page = Nokogiri::HTML5(@session.response.body)
    row = page.at_css("#experiment-#{run.id}")
    line = page.at_css("#experiment_line .experiment-line")
    raise MissingHook, "#{name}: a started run draws no row" if row.nil?
    raise MissingHook, "#{name}: a started run says nothing above the card" if line.nil?

    {
      row: row.to_html.gsub("experiment-#{run.id}", "experiment-new").gsub(/(experiment|edit)=#{run.id}\b/, '\\1=new').gsub("experiments/#{run.id}/", "experiments/new/"),
      line: line.to_html
    }
  ensure
    Experiment.where(id: run.id).delete_all if run
  end

  # The desk's list of questions as the app draws it with one on it, and with
  # that one ticked off: the app is asked to add it and to tick it, and the list
  # it answers with is read. Then the database is put back, so that no screen is
  # drawn with it.
  def question_list(name, asked:)
    list = nil
    ActiveRecord::Base.transaction(requires_new: true) do
      @session.post "/questions", params: { question: { text: "__TOUR_TEXT__" } }
      @session.patch "/questions/#{Question.order(:id).last.id}", params: { question: { done: true } } if asked
      @session.get "/appointment"
      list = Nokogiri::HTML5(@session.response.body).at_css("div#questions")
      raise ActiveRecord::Rollback
    end
    raise MissingHook, "#{name}: the desk draws no list of questions" if list.nil?

    list.to_html
  end

  def mark_hooks(shell, name)
    Tour::Screens::HOOKS.fetch(name, {}).each do |hook, selector|
      found = shell.css(selector)
      raise MissingHook, "#{name}: nothing matches #{selector.inspect} for “#{hook}”" if found.empty?

      # A thing may be known by more than one name (a day's tile is a day, and
      # sometimes the day the example opens).
      found.each { it["data-tour"] = [ it["data-tour"], hook ].compact.join(" ") }
    end
  end
end
