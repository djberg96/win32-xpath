# Run with ruby -Iext -Ilib bench/bench_loader.rb after building the extension.
require 'benchmark'
require 'tmpdir'
require 'win32/xpath'

# Capture both implementations so they see the same loaded features.
original = method(:require)
original_relative = method(:require_relative)
require 'win32/xpath/loader'
wrapped = method(:require)
wrapped_relative = method(:require_relative)

def measure(label, methods)
  samples = [[], []]
  5.times do |round|
    [0, 1].rotate(round).each do |i|
      operation = methods[i]
      paths = yield
      elapsed = Benchmark.realtime { paths.each { |path| operation.call(path) } }
      samples[i] << elapsed * 1_000_000 / paths.length
    end
  end
  before, after = samples.map { |times| times.sort[2] }
  puts format('%-26s %10.2f %10.2f %8.2fx', label, before, after, before / after)
end

# Keep the fixtures relative to this source file for require_relative.
Dir.mktmpdir('xpath-loader', __dir__) do |dir|
  Dir.chdir(dir) do
    File.write('sample.rb', 'nil')
    require './sample'
    puts "#{RUBY_DESCRIPTION}, #{$LOADED_FEATURES.size} loaded features"
    puts 'Median microseconds per call over five rounds'
    puts format('%-26s %10s %10s %9s', 'Operation', 'C', 'C + loader', 'Speedup')
    requires = [original, wrapped]
    relatives = [original_relative, wrapped_relative]
    measure('repeat require ./sample', requires) { Array.new(10_000, './sample') }
    measure('repeat require absolute', requires) { Array.new(10_000, File.expand_path('sample.rb')) }
    measure('repeat require tmpdir', requires) { Array.new(10_000, 'tmpdir') }
    measure('repeat require_relative', relatives) { Array.new(10_000, "#{File.basename(dir)}/sample") }

    # Give every first load its own file. Keep setup outside the timed loop.
    sequence = 0
    measure('first require_relative', relatives) do
      Array.new(100) do
        name = "sample#{sequence += 1}"
        File.write("#{name}.rb", 'nil')
        "#{File.basename(dir)}/#{name}"
      end
    end
  end
end
