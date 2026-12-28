module TimeMachine
  # Where a day was opened from (SPEC §8.3): the tab and the month, carried in
  # the address to the day and back again. Only values the app knows travel.
  WayBack = Data.define(:metric, :month) do
    def self.from(params)
      return unless params[:from] == "time-machine"

      new(metric: Metric.all.map(&:key).find { it == params[:metric] },
          month: params[:month].to_s[/\A\d{4}-(0[1-9]|1[0-2])\z/])
    end

    def to_params = { from: "time-machine", metric: metric, month: month }.compact
  end
end
