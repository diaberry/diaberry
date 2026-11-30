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

  # `path` is where the real app draws it; `name` is what the tour calls it.
  def make(name, path)
    @session.get path
    raise "#{path} answered #{@session.response.status}" unless @session.response.successful?

    shell = Nokogiri::HTML5(@session.response.body).at_css("div.shell")
    raise "#{path} has no shell to keep" if shell.nil?

    LEFT_OUT.each { |selector| shell.css(selector).each(&:remove) }
    label_the_example(shell, name)
    mark_hooks(shell, name)

    html = shell.to_html.gsub(/\n[ \t]*\n(?:[ \t]*\n)+/, "\n\n").strip + "\n"
    # The copy is served as a view, so a tag that ERB would read is a bug in the
    # copy and not something to escape quietly.
    raise "#{path} draws text ERB would read" if html.include?("<%")

    html
  end

  private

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

  def mark_hooks(shell, name)
    Tour::Screens::HOOKS.fetch(name, {}).each do |hook, selector|
      found = shell.css(selector)
      raise MissingHook, "#{name}: nothing matches #{selector.inspect} for “#{hook}”" if found.empty?

      found.each { it["data-tour"] = hook }
    end
  end
end
