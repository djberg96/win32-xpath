# frozen_string_literal: true

require 'open3'
require 'tmpdir'

RSpec.describe 'win32/xpath/loader' do
  # Installing the loader changes Kernel for the lifetime of the process.
  def run_ruby(source)
    Dir.mktmpdir('xpath-loader') do |dir|
      paths = %w[lib ext].map { |path| "-I#{File.expand_path("../#{path}", __dir__)}" }
      output, errors, status = Open3.capture3(RbConfig.ruby, *paths, '-e', source, chdir: dir)
      expect(status).to be_success, errors
      output.lines.map(&:chomp)
    end
  end

  it 'wraps both require methods only when requested and preserves their visibility' do
    expect(run_ruby(<<~'RUBY')).to eq(%w[true true true true])
      names = [:require, :require_relative]
      methods = -> { names.flat_map { |name| [Kernel.instance_method(name), Kernel.method(name)] } }
      original = methods.call
      require 'win32/xpath'
      p methods.call == original
      require 'win32/xpath/loader'
      p methods.call.zip(original).all? { |wrapper, old| wrapper != old }
      p names.all? { |name| Kernel.private_method_defined?(name) }
      p names.all? { |name| Kernel.respond_to?(name) }
    RUBY
  end

  it 'expands repeat requires before delegating to Ruby' do
    expect(run_ruby(<<~'RUBY')).to eq(%w[relative true absolute false absolute false 1])
      module Kernel
        alias previous_require require
        def require(path)
          puts File.absolute_path?(path) ? 'absolute' : 'relative' if path.include?('fixture')
          previous_require(path)
        end
      end
      require 'win32/xpath/loader'
      File.write('fixture.rb', '$runs = $runs.to_i + 1')
      p require './fixture'
      p require './fixture'.encode('UTF-8')
      p require '.\fixture.rb'.encode('IBM437')
      p $runs
    RUBY
  end

  it 'works with a loader that aliases require after installation' do
    expect(run_ruby(<<~'RUBY')).to eq(%w[true false 2])
      require 'win32/xpath/loader'
      module Kernel
        alias earlier_require require
        def require(feature)
          $calls = $calls.to_i + 1
          earlier_require(feature)
        end
        module_function :require
      end
      File.write('fixture.rb', 'nil')
      p require './fixture'
      p Kernel.require './fixture'
      p $calls
    RUBY
  end

  it 'respects changes to the working directory and loaded features' do
    expect(run_ruby(<<~'RUBY')).to eq(%w[first true false second true false first true])
      require 'win32/xpath/loader'
      File.write('fixture.rb', 'puts :first')
      Dir.mkdir('other')
      File.write('other/fixture.rb', 'puts :second')
      p Kernel.require './fixture.rb'
      p require './fixture'
      Dir.chdir('other') do
        p require './fixture'
        p Kernel.require '../fixture'
      end
      $LOADED_FEATURES.delete(File.expand_path('fixture.rb'))
      p require './fixture'
    RUBY
  end

  it 'leaves named features, native extensions and path-like objects to Ruby' do
    expect(run_ruby(<<~'RUBY')).to eq(%w[first true false second true true])
      require 'win32/xpath/loader'
      %w[first second].each do |dir|
        Dir.mkdir(dir)
        File.write("#{dir}/xpath_fixture.rb", "puts :#{dir}")
      end
      $LOAD_PATH.unshift(File.expand_path('first'))
      p require 'xpath_fixture'
      $LOAD_PATH.unshift(File.expand_path('second'))
      p require 'xpath_fixture'
      path = Object.new
      def path.to_path = './second/xpath_fixture.rb'
      p require path
      require 'stringio'
      p StringIO.new('ok').read == 'ok'
    RUBY
  end

  it 'leaves both forms of load untouched' do
    expect(run_ruby(<<~'RUBY')).to eq(%w[true true])
      instance_load = Kernel.instance_method(:load)
      module_load = Kernel.method(:load)
      require 'win32/xpath/loader'
      p Kernel.instance_method(:load) == instance_load
      p Kernel.method(:load) == module_load
    RUBY
  end

  it 'preserves missing paths and never retries nested failures' do
    expect(run_ruby(<<~'RUBY')).to eq(%w[./missing ./missing.rb ./nested 1])
      require 'win32/xpath/loader'
      File.write('broken.rb', '$runs = $runs.to_i + 1; require "./nested"')
      %w[./missing ./missing.rb ./broken.rb].each do |path|
        require path
      rescue LoadError => error
        puts error.path
      end
      p $runs
    RUBY
  end

  it 'resolves each require_relative from its caller even after a directory change' do
    expect(run_ruby(<<~'RUBY')).to eq(%w[nested true true false false])
      require 'win32/xpath/loader'
      Dir.mkdir('lib')
      Dir.mkdir('lib/sub')
      File.write('sibling.rb', 'raise "wrong directory"')
      File.write('lib/sibling.rb', 'puts :nested')
      File.write('lib/sub/first.rb', 'p Kernel.require_relative "../sibling.rb"')
      File.write('lib/entry.rb', <<~'ENTRY')
        Dir.chdir('lib/sub') do
          p require_relative 'sub/first'
          p require_relative 'sibling'
          p Kernel.require_relative File.join(__dir__, 'sibling.rb')
        end
      ENTRY
      require './lib/entry'
    RUBY
  end

  it 'keeps tildes literal and accepts path-like arguments to require_relative' do
    expect(run_ruby(<<~'RUBY')).to eq(%w[true false])
      require 'win32/xpath/loader'
      Dir.mkdir('~')
      File.write('~/literal.rb', 'nil')
      File.write('entry.rb', <<~'ENTRY')
        p require_relative '~/literal'
        path = Object.new
        def path.to_path = './~/literal.rb'
        p require_relative path
      ENTRY
      require './entry'
    RUBY
  end

  it 'matches Ruby for command-line, evaluated and missing caller-relative paths' do
    expect(run_ruby(<<~'RUBY')).to eq(%w[true true true true])
      def missing
        yield
      rescue LoadError => error
        [error.path, error.message]
      end
      File.write('entry.rb', 'require_relative "absent"')
      def errors
        [
          missing { require_relative 'absent' },
          missing { eval("require_relative 'absent'") },
          missing { eval("require_relative 'absent'", binding, 'lib/feature.rb') },
          missing { require './entry' }
        ]
      end
      original = errors
      require 'win32/xpath/loader'
      errors.zip(original).each { |actual, expected| p actual == expected && !actual.nil? }
    RUBY
  end

  it 'leaves concurrent and circular loading to Ruby' do
    expect(run_ruby(<<~'RUBY')).to eq(%w[1 1 1])
      require 'win32/xpath/loader'
      Dir.mkdir('lib')
      File.write('lib/a.rb', 'require_relative "b"; $runs = $runs.to_i + 1')
      File.write('lib/b.rb', 'require_relative "a"')
      results = 2.times.map { Thread.new { require './lib/a' } }.map(&:value)
      p results.count(true), results.count(false), $runs
    RUBY
  end
end
