module Ui
  class ChartDatasets
    def initialize
      @data = {}
    end

    def add(**series)
      ref = SecureRandom.uuid
      @data[ref] = series
      ref
    end

    def [](ref)
      @data[ref]
    end
  end
end
