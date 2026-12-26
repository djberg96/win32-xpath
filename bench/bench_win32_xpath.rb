iterations = Integer(ENV.fetch('ITERATIONS', '100000'))
rounds = Integer(ENV.fetch('ROUNDS', '5'))
abort 'ITERATIONS must be positive' unless iterations.positive?
abort 'ROUNDS must be positive and odd' unless rounds.positive? && rounds.odd?

cases = {
  'relative' => ['foo/bar'],
  'absolute' => ['C:/foo/bar'],
  'UNC' => ['//foo/bar'],
  'extra separators' => ['foo//bar///'],
  'home' => ['~'],
  'home with suffix' => ['~/documents'],
  'empty' => [''],
  'current directory' => ['.'],
  'empty with base' => ['', '~'],
  'relative with base' => ['foo', 'C:/temp'],
  'parent with base' => ['../a', 'C:/temp/xxx'],
  'Unicode with base' => ['café/日本語', 'C:/temp'],
  'long path' => ['a' * 1024]
}

# Capture each definition before the next one replaces File.expand_path.
# Load the extension directly so a missing build cannot silently select FFI.
core = File.method(:expand_path)
require_relative '../ext/win32/xpath.so'
native = File.method(:expand_path)
require_relative '../lib/win32/xpath/ffi'
fallback = File.method(:expand_path)
methods = [core, native, fallback]
abort 'Expected three distinct implementations' unless methods.uniq.size == 3

STDOUT.sync = true
puts "#{RUBY_DESCRIPTION}, ffi #{FFI::VERSION}"
puts "Median microseconds per call over #{rounds} rounds of #{iterations} calls per case"
puts '| Case | Core Ruby | C | FFI | Core time / C | FFI time / C |'
puts '|---|---:|---:|---:|---:|---:|'

cases.each do |label, args|
  results = methods.map { |method| method.call(*args) }
  abort "Path results differ for #{label}" unless results.uniq.size == 1

  samples = Array.new(methods.size) { [] }
  methods.each { |method| 100.times { method.call(*args) } }
  rounds.times do |round|
    methods.each_index.to_a.rotate(round).each do |index|
      method = methods[index]
      GC.start
      start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      iterations.times { method.call(*args) }
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
      samples[index] << elapsed * 1_000_000 / iterations
    end
  end

  ruby_us, c_us, ffi_us = samples.map { |times| times.sort[rounds / 2] }
  puts format('| %s | %.3f | %.3f | %.3f | %.2fx | %.2fx |',
              label, ruby_us, c_us, ffi_us, ruby_us / c_us, ffi_us / c_us)
end
