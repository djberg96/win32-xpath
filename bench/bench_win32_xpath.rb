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
  # Match the length of "documents" without depending on its on-disk case.
  'home with suffix' => ['~/xpath-doc'],
  'empty' => [''],
  'current directory' => ['.'],
  'empty with base' => ['', '~'],
  'relative with base' => ['foo', 'C:/temp'],
  'parent with base' => ['../a', 'C:/temp/xxx'],
  'Unicode with base' => ['café/日本語', 'C:/temp'],
  'long path' => ['a' * 1024]
}

# Save Ruby's implementation before loading the local extension.
core = File.method(:expand_path)
require_relative '../ext/win32/xpath'
native = File.method(:expand_path)
abort 'The extension did not replace File.expand_path' if core == native
methods = [core, native]

cases.each do |label, args|
  ruby_path, native_path = methods.map { |method| method.call(*args) }
  next if ruby_path == native_path

  abort "Path results differ for #{label} (#{args.inspect})\n" \
        "  Core Ruby: #{ruby_path.inspect}\n  C: #{native_path.inspect}"
end

STDOUT.sync = true
puts RUBY_DESCRIPTION
puts "Median microseconds per call over #{rounds} rounds of #{iterations} calls per case"
puts '| Case | Core Ruby | C | Core time / C |'
puts '|---|---:|---:|---:|'

cases.each do |label, args|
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

  ruby_us, c_us = samples.map { |times| times.sort[rounds / 2] }
  puts format('| %s | %.3f | %.3f | %.2fx |', label, ruby_us, c_us, ruby_us / c_us)
end
