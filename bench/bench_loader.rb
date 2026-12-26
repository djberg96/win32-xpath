# Run with ruby -Iext -Ilib bench/bench_loader.rb after building the extension.
require 'benchmark'
require 'tmpdir'
require 'win32/xpath'

# Capture both implementations so they see the same loaded features.
original = method(:require)
require 'win32/xpath/loader'
wrapped = method(:require)

def measure(label, path, methods, iterations)
  samples = [[], []]
  5.times do |round|
    [0, 1].rotate(round).each do |i|
      operation = methods[i]
      elapsed = Benchmark.realtime { iterations.times { operation.call(path) } }
      samples[i] << elapsed * 1_000_000 / iterations
    end
  end
  before, after = samples.map { |times| times.sort[2] }
  puts format('%-24s %10.2f %10.2f %8.2fx', label, before, after, before / after)
end

Dir.mktmpdir('xpath-loader') do |dir|
  Dir.chdir(dir) do
    File.write('sample.rb', 'nil')
    require './sample'
    puts "#{RUBY_DESCRIPTION}, #{$LOADED_FEATURES.size} loaded features"
    puts 'Median microseconds per call over five rounds'
    puts format('%-24s %10s %10s %9s', 'Operation', 'C', 'C + loader', 'Speedup')
    requires = [original, wrapped]
    measure('repeat require ./sample', './sample', requires, 10_000)
    measure('repeat require absolute', File.expand_path('sample.rb'), requires, 10_000)
    measure('repeat require tmpdir', 'tmpdir', requires, 10_000)
  end
end
