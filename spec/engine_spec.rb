require 'spec_helper'

describe PhilioUCI::Engine do
  it 'requires an engine path' do
    expect { described_class.new({}) }.to raise_error(PhilioUCI::InvalidEngineOptionException)
  end

  it 'rejects a missing engine executable' do
    expect { described_class.new(engine_path: '/no-such-directory/stockfish') }
      .to raise_error(PhilioUCI::InvalidEngineOptionException)
  end

  context 'with a connected engine' do
    let(:engine_path) { '/engines/test engine' }

    before do
      @commands, output = IO.pipe
      input, @responses = IO.pipe
      input.set_encoding(Encoding::UTF_8)
      @streams = [@commands, output, input, @responses]
      allow(Open3).to receive(:popen2).with([engine_path, engine_path]).and_return([output, input])
      @engine = described_class.new(engine_path: engine_path, movetime: 200, response_timeout: 1)
    end

    after do
      @streams.each { |stream| stream.close unless stream.closed? }
    end

    def reply(*lines)
      Thread.new do
        command = @commands.gets
        @responses.write(lines.join)
        command
      end
    end

    def expect_command(line)
      expect(@commands.wait_readable(1)).to be_truthy
      expect(@commands.gets).to eq("#{line}\n")
    end

    it 'keeps the engine configuration and input/output accessors' do
      expect(@engine.engine_path).to eq(engine_path)
      expect(@engine.movetime).to eq(200)
      expect(@engine.output).to eq(@streams[1])
      expect(@engine.input).to eq(@streams[2])
      expect(described_class.new(engine_path: engine_path).movetime).to eq(10)
    end

    it 'waits for complete acknowledgments without sending commands twice or consuming later output' do
      handshake = reply("id name Tést Engine\r\n", "option name Hash type spin default 16\r\n",
                        " \tuciok\r\n", "registration error\r\n")
      expect(@engine.send_command('uci'.freeze).map(&:strip)).to eq(
        ['id name Tést Engine', 'option name Hash type spin default 16', 'uciok']
      )
      expect(handshake.value).to eq("uci\n")
      expect(@engine.engine_response.map(&:strip)).to eq(['registration error'])

      ready = reply("readyok\r")
      expect(@engine.send_command('isready')).to eq(["readyok\r"])
      expect(ready.value).to eq("isready\n")
    end

    it 'supports standard commands and passes all position and search arguments through' do
      commands = [
        ['debug', 'on'],
        ['debug', 'off'],
        ['register', 'later'],
        ['register', 'name', 'Test User', 'code', '12345'],
        ['setoption', 'name', 'Hash', 'value', 32],
        ['ucinewgame'],
        ['position', 'startpos', 'moves', %w(e2e4 e7e5)],
        ['position', 'fen', '8/8/8/8/8/3k4/8/4K3 w - - 0 1'],
        ['go', 'wtime', 1000, 'btime', 2000, 'winc', 50, 'binc', 50, 'movestogo', 10],
        ['go', 'depth', 4, 'nodes', 100, 'mate', 2, 'movetime', 45, 'searchmoves', %w(e2e4 d2d4)],
        ['go', 'ponder'],
        ['ponderhit'],
        ['go', 'infinite'],
        ['stop']
      ]

      commands.each do |command|
        expect(@engine.send_command(*command)).to eq([])
        expect_command(command.join(' '))
      end
    end

    it 'writes arbitrary engine options including false, empty strings, and buttons' do
      expect(@engine.send_engine_option('Ponder', false)).to eq(true)
      expect_command('setoption name Ponder value false')
      expect(@engine.send_engine_option('Eval File', '/chess engines/test.nnue')).to eq(true)
      expect_command('setoption name Eval File value /chess engines/test.nnue')
      expect(@engine.send_engine_option('SyzygyPath', '')).to eq(true)
      expect_command('setoption name SyzygyPath value <empty>')
      expect(@engine.send_engine_option('Clear Hash')).to eq(true)
      expect_command('setoption name Clear Hash')
    end

    it 'keeps searches asynchronous and buffers partial lines while waiting for bestmove' do
      expect(@engine.send_command('go', 'infinite')).to eq([])
      expect_command('go infinite')
      @responses.write('info depth 1')
      expect(@engine.engine_response).to eq([])

      ready = reply(" score cp 20 pv e2e4\n", "readyok\n")
      expect(@engine.send_command('isready')).to eq(["info depth 1 score cp 20 pv e2e4\n", "readyok\n"])
      expect(ready.value).to eq("isready\n")

      @engine.send_command('stop')
      expect_command('stop')
      @responses.write("bestmove e2e4 ponder e7e5\n")
      expect(@engine.engine_response(until_token: 'bestmove')).to eq(["bestmove e2e4 ponder e7e5\n"])
    end

    it 'reports a missing acknowledgment without waiting indefinitely' do
      engine = described_class.new(engine_path: engine_path, response_timeout: 0.05)
      @responses.write("id name Test Engine\n")
      expect { engine.send_command('uci') }.to raise_error(Timeout::Error, /uciok/)
      expect_command('uci')
      expect(engine.engine_response).to eq(["id name Test Engine\n"])
    end

    it 'distinguishes EOF from a timeout and tolerates EOF when polling' do
      @responses.write("info depth 1 pv e2e4\n")
      @responses.close
      expect { @engine.send_command('isready') }.to raise_error(EOFError, /readyok/)
      expect(@engine.engine_response).to eq(["info depth 1 pv e2e4\n"])
      expect(@engine.engine_response).to eq([])
    end

    it 'resends the original command on a new connection after a broken pipe' do
      @commands.close
      commands, output = IO.pipe
      input, responses = IO.pipe
      @streams.concat([commands, output, input, responses])
      expect(Open3).to receive(:popen2).with([engine_path, engine_path]).once.and_return([output, input])

      expect(@engine.send_command('position', 'startpos')).to eq([])
      expect(commands.wait_readable(1)).to be_truthy
      expect(commands.gets).to eq("position startpos\n")
    end

    it 'does not reconnect when the retry limit is zero' do
      engine = described_class.new(engine_path: engine_path, reconnections: 0)
      @commands.close
      expect(Open3).not_to receive(:popen2)
      expect { engine.send_command('position', 'startpos') }.to raise_error(Errno::EPIPE)
    end

    it 'rejects unsupported commands and multiline commands or option values' do
      expect { @engine.send_command('unknown') }.to raise_error(PhilioUCI::InvalidEngineCallException)
      expect { @engine.send_command('position', "startpos\nquit") }
        .to raise_error(PhilioUCI::InvalidEngineCallException)
      expect { @engine.send_engine_option('Hash', "32\rquit") }
        .to raise_error(PhilioUCI::InvalidEngineCallException)
      expect(@commands.read_nonblock(1, exception: false)).to eq(:wait_readable)
    end

    it 'sends quit and closes both streams without waiting for a response' do
      expect(@engine.send_command('quit')).to eq([])
      expect_command('quit')
      expect(@engine.input).to be_closed
      expect(@engine.output).to be_closed
      expect(@engine.send_command('quit')).to eq([])
      expect(@commands.gets).to be_nil
    end
  end
end
