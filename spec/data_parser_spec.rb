require 'spec_helper'

describe PhilioUCI::DataParser do
  it 'shoud properly parse eval string' do
    eval_string = ['info score cp 20  depth 3 nodes 423 time 15 pv f1c4 g8f6 b1c3']
    result = PhilioUCI::DataParser.parse_eval_strings(eval_string)["15"]
    expect(result[:depth]).to eq 3
    expect(result[:score]).to eq 0.2
    expect(result[:time]).to eq 0.015
    expect(result[:variation]).to eq 'f1c4 g8f6 b1c3'
  end

  it 'ignores non-PV output and stops parsing at an info string' do
    lines = [
      'id name Test Engine',
      'info currmove e2e4 currmovenumber 1',
      'info string example depth 4 pv e2e4',
      'info depth 3 pv',
      'bestmove e2e4 ponder e7e5'
    ]

    expect(described_class.parse_eval_strings(lines)).to eq({})
  end

  it 'uses the MultiPV index independent of field order and keeps the latest line' do
    lines = [
      'info depth 4 multipv 1 score cp 20 time 8 pv e2e4',
      " \tinfo pv d2d4 d7d5 time 12 multipv 2 score cp -32 upperbound depth 5",
      'info depth 5 multipv 1 score mate -3 lowerbound pv e7e8q string mate'
    ]

    expect(described_class.parse_eval_strings(lines)).to eq(
      '1' => { depth: 5, multipv: 1, mate: -3, score_bound: :lowerbound, variation: 'e7e8q' },
      '2' => { depth: 5, multipv: 2, score: -0.32, score_bound: :upperbound, time: 0.012, variation: 'd2d4 d7d5' }
    )
  end

  it 'accepts a variation without numeric fields' do
    expect(described_class.parse_eval_strings(['info pv 0000'])).to eq('1' => { variation: '0000' })
  end
end
