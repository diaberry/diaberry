module Insights
  module Rules
    class Base
      TONES = %i[high low good note warn].freeze

      def self.key = name.demodulize.underscore

      def initialize(context)
        @context = context
      end

      # Rules return a Candidate or nil.
      def call = nil

      private

      attr_reader :context

      def candidate(rank:, dot:, title:, body:, ask: nil, group: nil)
        raise ArgumentError, "unknown tone #{dot}" unless TONES.include?(dot)
        Candidate.new(rule: self.class.key, rank: rank, tone: dot, title: title,
                      body: body, ask: ask, group: group)
      end

      def fmt(value) = context.format(value)
      def unit = context.unit_label
      def period = context.period_word
      def pct(value) = value.round
    end
  end
end
