module RubyPrune
  class Progress
    FRAMES = %w[⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏].freeze
    CLEAR = "\r\e[2K"

    attr_accessor :message
    attr_reader :projects

    def initialize(io = $stderr)
      @io = io
      @projects = 0
      @message = "Detecting Ruby installations..."
    end

    def projects=(count)
      @projects = count
      @message = "Scanning projects... #{count} found"
    end

    def run
      @io.print CLEAR, FRAMES.first, " ", message
      spinner = Thread.new do
        FRAMES.rotate.cycle do |frame|
          sleep 0.1
          @io.print CLEAR, frame, " ", message
        end
      end
      yield
    ensure
      spinner&.kill&.join
      @io.print CLEAR
    end
  end
end
