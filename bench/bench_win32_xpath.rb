require 'benchmark'

iterations = Integer(ENV.fetch('ITERATIONS', '100000'))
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
  'long path' => ['a' * 1024]
}

puts "#{RUBY_DESCRIPTION}\n#{iterations} calls per case"
['Ruby', 'win32-xpath'].each do |implementation|
  require 'win32/xpath' if implementation == 'win32-xpath'
  puts "\n#{implementation}"
  Benchmark.bm(22) do |benchmark|
    cases.each do |label, args|
      benchmark.report(label) do
        iterations.times { File.expand_path(*args) }
      end
    end
  end
end
