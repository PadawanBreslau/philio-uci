require 'open3'
require 'io/wait'
require 'timeout'

module PhilioUCI
  class Engine
    VALID_COMMANDS = %w(uci debug isready setoption register ucinewgame position go stop ponderhit quit).freeze
    ACKNOWLEDGMENTS = { 'uci' => 'uciok', 'isready' => 'readyok' }.freeze

    attr_reader :engine_path, :movetime, :output, :input

    def initialize(options)
      raise InvalidEngineOptionException unless options[:engine_path]
      @engine_path = options[:engine_path]
      @movetime = options[:movetime] || 10
      @engine_reconnection = options[:reconnections] || 3
      @response_timeout = options[:response_timeout] || 5
      connect
    end

    def establish_connection_with_engine
      Open3.popen2([@engine_path, @engine_path])
    rescue Errno::ENOENT, Errno::EACCES
      raise InvalidEngineOptionException.new("Not a proper engine path")
    end

    def send_command(command, *args)
      raise InvalidEngineCallException.new("Not a supported call: #{command}") unless VALID_COMMANDS.include?(command)

      line = [command, *args].join(' ')
      return quit(line) if command == 'quit'

      write_command(line)
      engine_response(until_token: ACKNOWLEDGMENTS[command])
    end

    def send_engine_option(option, value = nil)
      if option.to_s.strip.empty?
        raise InvalidEngineCallException.new("An option name is required")
      end

      line = "setoption name #{option}"
      line += " value #{value == '' ? '<empty>' : value}" unless value.nil?
      write_command(line)
      true
    end

    def engine_response(until_token: nil, timeout: nil)
      lines = []
      deadline = monotonic_time + (timeout || @response_timeout) if until_token
      matched = false
      loop do
        while (line = @response_buffer.slice!(/\A[^\r\n]*(?:\r\n|\n\r|[\r\n])/))
          next if line.strip.empty?
          lines << line
          if until_token && line.split.first == until_token
            matched = true
            break
          end
        end
        break if matched

        remaining = deadline - monotonic_time if deadline
        if deadline && (remaining <= 0 || !@input.wait_readable(remaining))
          raise Timeout::Error, "Timed out waiting for #{until_token}"
        end

        case chunk = @input.read_nonblock(4096, exception: false)
        when :wait_readable
          break unless until_token
        when nil
          raise EOFError, "Engine exited before #{until_token}" if until_token
          break
        else
          @response_buffer << chunk
        end
      end
      encoding = @input.external_encoding || Encoding.default_external
      lines.each { |line| line.force_encoding(encoding) }
    rescue Timeout::Error, EOFError
      @response_buffer.prepend(lines.join)
      raise
    end

    private

    def connect
      @output, @input = establish_connection_with_engine
      @response_buffer = ''.b
    end

    def write_command(line)
      validate_line(line)
      reconnections = @engine_reconnection
      begin
        @output.puts(line)
      rescue Errno::EPIPE
        raise unless reconnections > 0

        reconnections -= 1
        close_streams
        connect
        retry
      end
    end

    def quit(line)
      validate_line(line)
      begin
        @output.puts(line) unless @output.closed?
        []
      rescue Errno::EPIPE
        []
      ensure
        close_streams
      end
    end

    def validate_line(line)
      if line.match?(/[\r\n\0]/)
        raise InvalidEngineCallException.new("A UCI command must be a single line")
      end
    end

    def close_streams
      @output.close unless @output.closed?
      @input.close unless @input.closed?
    end

    def monotonic_time
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end

  class InvalidEngineOptionException < Exception;end

  class InvalidEngineCallException < Exception;end
end
