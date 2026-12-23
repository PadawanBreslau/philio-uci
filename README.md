# Philio UCI

`philio_uci` is a Ruby client for the [Universal Chess Interface (UCI)](https://backscattering.de/chess/uci/).
It sends commands to a locally installed chess engine, such as Stockfish, and
reads the engine's responses. It does not include an engine or validate chess moves.

## Installation

Install a UCI engine separately and note the path to its executable. To install
the gem from this checkout:

```sh
gem build philio_uci.gemspec
gem install ./philio_uci-*.gem
```

## Analyze a position

```ruby
require 'philio_uci'

engine = PhilioUCI::Engine.new(engine_path: '/usr/games/stockfish')

begin
  # Includes the engine's identity and advertised options.
  handshake = engine.send_command('uci')
  if handshake.any? { |line| line.start_with?('option name MultiPV ') }
    engine.send_engine_option('MultiPV', 2)
  end

  engine.send_command('ucinewgame')
  engine.send_command('isready')
  engine.send_command('position', 'startpos', 'moves', 'e2e4', 'e7e5')

  lines = engine.send_command('go', 'depth', 12)
  unless lines.any? { |line| line.split.first == 'bestmove' }
    lines.concat(engine.engine_response(until_token: 'bestmove', timeout: 30))
  end

  puts lines.find { |line| line.split.first == 'bestmove' }
  p PhilioUCI::DataParser.parse_eval_strings(lines)
ensure
  engine.send_command('quit')
end
```

## Command and response behavior

- `send_command` supports all standard client commands: `uci`, `debug`,
  `isready`, `setoption`, `register`, `ucinewgame`, `position`, `go`, `stop`,
  `ponderhit`, and `quit`. Arguments are sent as supplied. For example, use
  `position` with `startpos` or `fen`, and pass time controls, `depth`, `nodes`,
  `mate`, `searchmoves`, `ponder`, or `infinite` to `go`. When using
  `searchmoves` with Stockfish, pass it after the other `go` arguments.
- `send_engine_option(name, value = nil)` writes an option and returns `true`
  once written, not once accepted. Use only options your engine advertises.
  A `nil` value omits the value for button options (`Clear Hash`), `false` is
  sent as `false`, and `''` is sent as `<empty>`. Use `isready` to synchronize
  after changing options or sending `ucinewgame`.
- `uci` and `isready` wait for `uciok` and `readyok`, respectively. The default
  timeout is five seconds; set `response_timeout:` in the constructor to change
  it. A missing acknowledgment raises `Timeout::Error`, or `EOFError` if the
  engine exits first. Lines received before either error remain available
  through `engine_response`.
- Other commands return an array of complete output lines already available
  (often empty). `go`, `stop`, and `ponderhit` do not wait for search completion.
  Keep the lines returned by commands during a search and call `engine_response`
  to poll for more, or use `engine_response(until_token: 'bestmove')` to wait
  for the result. For an infinite or pondering search, send `stop` when you
  want it to end. `quit` sends the command and closes both streams; create a
  new client if you need to send more commands.
- Engine responses are returned as text, including `id`, `option`,
  `registration`, `copyprotection`, and `bestmove`. Engine diagnostics on
  standard error are not included. Your application decides how to act on
  protocol messages. Engine-specific commands outside the standard
  command set are not supported. The `reconnections:` setting controls write
  retries after a broken pipe (default: three); a restarted engine does not
  retain its previous position or options.

`PhilioUCI::DataParser.parse_eval_strings` extracts principal variations from
mixed engine output. Each entry contains `:variation` and, when reported, depth,
elapsed time in seconds, and a score. Centipawn scores become pawn units in
`:score`; mate distances are signed move counts in `:mate`. Score bounds are
preserved in `:score_bound`. Entries are keyed by the string form of `multipv`;
if omitted, the parser keeps the legacy numeric token immediately before `pv`
as the key, or uses `"1"` if none is present.

## Development

```sh
bundle install
bundle exec rspec
```

The tests use local pipes to simulate engine responses and do not require Stockfish.

## Build and publish

After updating the version in `VERSION`, build the release gem and publish it to
RubyGems:

```sh
bundle install
bundle exec rspec
gem build philio_uci.gemspec
gem push philio_uci-1.0.0.gem
```

The `gem push` command requires a RubyGems account and configured credentials.
