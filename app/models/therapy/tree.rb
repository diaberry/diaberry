module Therapy
  # The loop app's own settings hierarchy, as data (SPEC §8.11.1).
  #
  # The sheet reproduces the app's tree verbatim, because the user's mental
  # model is their phone's Settings screen: `Insulin Sensitivities` not
  # "Insulin Sensitiveness", `Skip Neutral Temps`, `Target Behavior` in US
  # spelling. Names keep each app's own capitalisation exactly — the user is
  # matching them against a screen in their hand.
  #
  # One file per app under `trees/`, one line per row. **Adding a setting to
  # track is adding one line, and nothing else changes**: the sheet, the
  # editors, the seed, the first-run gate and the timeline all read the tree.
  class Tree
    Section = Struct.new(:id, :name, :note, :groups, :preset_kinds, keyword_init: true) do
      def rows = groups.flat_map(&:rows)
      def presets? = preset_kinds.any?
    end

    # A caption, and the rows under it. `fold: true` renders the caption as a
    # fold header with a right-aligned note and starts closed — Trio's
    # Additionals, Loop's Algorithm Experiments, AndroidAPS's Advanced Settings,
    # all of them settings most people never touch.
    Group = Struct.new(:section, :caption, :note, :fold, :rows, keyword_init: true) do
      def fold? = !!fold
      def captioned? = caption.present?
      # Only a foldable group needs one, and every foldable group has a
      # caption, so this is unique wherever it is used.
      def key = "#{section}/#{caption.parameterize}"
    end

    # The rows a new preset is built with, and the words the add flow uses.
    # `caption` prefixes the group ("Adjustment · Sleep"); `label` is the chip
    # the user picks ("Temporary Target", which Trio's own UI calls a temp
    # target and Diaberry spells out).
    PresetTemplate = Struct.new(:kind, :caption, :label, :placeholder, :rows,
                                keyword_init: true)

    attr_reader :aid_app, :title, :sections, :preset_templates

    def self.define(aid_app, title:, &block)
      Builder.new(aid_app, title).build(&block)
    end

    # Nil in Sidecar mode, where Diaberry never learns what is behind the
    # Nightscout it reads — which is why there is no Therapy tab at all there
    # (SPEC §7.2).
    def self.for(aid_app)
      return nil unless User::AID_APPS.include?(aid_app.to_s)
      Trees.const_get(aid_app.to_s.camelize)
    end

    attr_reader :rows, :groups, :preset_kinds

    # Built once at boot and frozen: a tree is the same for the life of the
    # process, so everything derived from it is worked out here rather than
    # memoised behind a lazy reader that a frozen object cannot write to.
    def initialize(aid_app:, title:, sections:, preset_templates:)
      @aid_app = aid_app.to_s
      @title = title
      @sections = sections.freeze
      @preset_templates = preset_templates.freeze
      @rows = sections.flat_map(&:rows).freeze
      @groups = sections.flat_map(&:groups).freeze
      @by_key = @rows.index_by(&:key).freeze
      @class_one_rows = @rows.select(&:class_one?).freeze
      @preset_kinds = preset_templates.map(&:kind).freeze
      freeze
    end

    def row(key) = @by_key[key.to_s]

    def section(id) = sections.find { it.id == id.to_s }

    # The rows the first run gates on: the ones this app ships no default for
    # (SPEC §8.11.6). Trio 12, Loop 10, AndroidAPS 12.
    attr_reader :class_one_rows

    def preset_template(kind) = preset_templates.find { it.kind == kind.to_s }

    def group(key) = groups.find { it.fold? && it.key == key.to_s }

    # The DSL. Every method here exists so a tree file reads like the phone's
    # Settings screen rather than like a data structure.
    class Builder
      ROW_TYPES = %w[num bool enum boolnum sched range text hour].freeze

      def initialize(aid_app, title)
        @aid_app = aid_app
        @title = title
        @sections = []
        @templates = []
      end

      def build(&block)
        instance_eval(&block)
        Tree.new(aid_app: @aid_app, title: @title, sections: @sections,
                 preset_templates: @templates)
      end

      def section(id, name, note: nil, presets: [])
        @section_id = id.to_s
        @groups = []
        yield if block_given?
        @sections << Section.new(id: id.to_s, name: name, note: note, groups: @groups,
                                 preset_kinds: presets.map(&:to_s).freeze)
      end

      def group(caption = nil, fold: false, note: nil)
        @rows = []
        yield
        @groups << Group.new(section: @section_id, caption: caption.to_s, note: note,
                             fold: fold, rows: @rows.freeze)
      end

      def preset_template(kind, caption:, label:, placeholder:)
        @rows = []
        # A preset's rows are keyed `preset:<id>/<row>` once one exists, so the
        # template's own section is a placeholder the template never uses.
        @section_id = "preset"
        yield
        @templates << PresetTemplate.new(kind: kind.to_s, caption: caption, label: label,
                                         placeholder: placeholder, rows: @rows.freeze)
      end

      ROW_TYPES.each do |type|
        define_method(type) do |id, name, **attributes|
          @rows << Row.new(id: id, name: name, type: type, section: @section_id, **attributes)
        end
      end
    end
  end
end
