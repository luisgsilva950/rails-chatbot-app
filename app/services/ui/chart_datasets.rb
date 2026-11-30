module Ui
  class ChartDatasets
    def initialize
      @data = {}
    end

    def add(result)
      ref = SecureRandom.uuid
      @data[ref] = result
      ref
    end

    def [](ref)
      @data[ref]
    end
  end
end
