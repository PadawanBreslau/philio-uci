module PhilioUCI
  class DataParser
    UCI_MOVE = /\A(?:[a-h][1-8][a-h][1-8][qrbn]?|0000)\z/

    def self.parse_eval_strings(evaluation)
      evaluation.each_with_object({}) do |line, results|
        tokens = line.split
        next unless tokens.shift == 'info'

        tokens = tokens.take(tokens.index('string')) if tokens.include?('string')
        pv_index = tokens.index('pv')
        next unless pv_index

        moves = tokens.drop(pv_index + 1).take_while { |token| UCI_MOVE.match?(token) }
        next if moves.empty?

        fields = tokens.take(pv_index) + tokens.drop(pv_index + 1 + moves.length)
        depth = numeric_field(fields, 'depth')
        time = numeric_field(fields, 'time')
        multipv = numeric_field(fields, 'multipv')
        result = { variation: moves.join(' ') }
        result[:depth] = depth if depth
        result[:time] = time / 1000.0 if time
        result[:multipv] = multipv if multipv
        parse_score(fields, result)

        legacy_key = tokens[pv_index - 1] if pv_index > 0
        key = multipv&.to_s || (legacy_key if legacy_key&.match?(/\A\d+\z/)) || '1'
        results[key] = result
      end
    end

    def self.numeric_field(fields, name)
      index = fields.index(name)
      Integer(fields[index + 1], 10, exception: false) if index
    end
    private_class_method :numeric_field

    def self.parse_score(fields, result)
      index = fields.index('score')
      return unless index

      type, number, bound = fields[index + 1, 3]
      number = Integer(number, 10, exception: false)
      return unless number && %w(cp mate).include?(type)

      if type == 'cp'
        result[:score] = number / 100.0
      else
        result[:mate] = number
      end
      result[:score_bound] = bound.to_sym if %w(lowerbound upperbound).include?(bound)
    end
    private_class_method :parse_score
  end
end
