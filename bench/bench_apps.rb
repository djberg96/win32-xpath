# Run with plain ruby after building the extension. See bench/RESULTS.md.
# Each sample gets its own Ruby process so framework initialization sees
# only one implementation of File.expand_path.
module AppBench
  extend self

  # Use the same measurement boundaries for the separate call-count and
  # timing runs. The WEBrick handler runs on the server thread.
  def reading
    @profile ? @calls : Process.clock_gettime(Process::CLOCK_MONOTONIC, :float_millisecond)
  end

  module TimedService
    attr_accessor :service_total

    def service(req, res)
      before = AppBench.reading
      super
    ensure
      self.service_total += AppBench.reading - before
    end
  end

  def boot
    original = File.method(:expand_path)
    @calls = 0
    start = reading
    if @mode != 'core'
      require_relative '../ext/win32/xpath'
      abort 'Native extension already loaded' if original == File.method(:expand_path)
      require_relative '../lib/win32/xpath/loader' if @mode == 'loader'
    end

    if @profile
      counter = Module.new
      record = -> { @calls += 1 }
      counter.define_method(:expand_path) do |*args|
        record.call
        super(*args)
      end
      File.singleton_class.prepend(counter)
    end

    yield
    @results['Boot'] = reading - start
  end

  def requests(label, server = nil)
    10.times { yield }
    GC.start
    server.service_total = 0.0 if server
    start = reading
    @requests.times { yield }
    @results[label] = (reading - start).to_f / @requests
    @results["#{label} handler"] = server.service_total / @requests if server
  end

  # Exercise WEBrick's parser, dispatch, file reads and response writer
  # without sending bytes over a socket.
  def direct_requests(server, path, expected)
    require 'stringio'
    raw = "GET #{path} HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n"
    requests(path, server) do
      req = WEBrick::HTTPRequest.new(server.config)
      req.parse(StringIO.new(raw))
      res = WEBrick::HTTPResponse.new(server.config)
      res.request_method = req.request_method
      res.request_uri = req.request_uri
      res.request_http_version = req.http_version
      server.service(req, res)
      output = StringIO.new
      res.send_response(output)
      raise "Unexpected response for #{path}" unless
        res.status == 200 && output.string.partition("\r\n\r\n").last == expected
    end
  end

  def webrick(direct)
    require 'tmpdir'
    require 'net/http'
    Dir.mktmpdir('xpath-web') do |root|
      Dir.mkdir(File.join(root, 'assets'))
      Dir.mkdir(File.join(root, 'assets/css'))
      content = "body { color: #123; }\n" * 50
      File.binwrite(File.join(root, 'assets/css/site.css'), content)
      ready = Queue.new
      server = thread = nil
      begin
        boot do
          require 'webrick'
          server = WEBrick::HTTPServer.new(
            BindAddress: '127.0.0.1', Port: 0, DocumentRoot: root,
            AccessLog: [], Logger: WEBrick::Log.new(File::NULL),
            AcceptCallback: ->(socket) { socket.setsockopt(:TCP, :NODELAY, 1) },
            StartCallback: -> { ready << true }
          )
          server.extend(TimedService)
          server.service_total = 0.0
          server.mount_proc('/ping') { |_req, res| res.body = 'pong' }
          thread = Thread.new { server.start }
          ready.pop
        end
        @version = "WEBrick #{WEBrick::VERSION}"
        routes = { '/ping' => 'pong', '/assets/css/site.css' => content }
        if direct
          routes.each { |path, expected| direct_requests(server, path, expected) }
          return
        end
        Net::HTTP.start('127.0.0.1', server.config[:Port], nil) do |http|
          routes.each do |path, expected|
            requests(path, server) do
              response = http.get(path)
              raise "Unexpected response for #{path}: #{response.code}" unless
                response.code == '200' && response.body == expected
            end
          end
        end
      ensure
        server&.shutdown
        thread&.join
      end
    end
  end

  def rails(root)
    Dir.chdir(root) do
      ENV['BUNDLE_GEMFILE'] = File.absolute_path('Gemfile')
      ENV['RAILS_ENV'] = ENV['RACK_ENV'] = 'test'
      boot { require File.absolute_path('config/environment.rb') }
      @version = "Rails #{Rails.version}"
      client = Rack::MockRequest.new(Rails.application)
      requests('/login') do
        response = client.get('/login')
        raise "Unexpected login response: #{response.status}" unless
          response.status == 200 && response.body.include?('Please Log In')
      end
    end
  end

  def run(app = nil, root = nil)
    abort 'Usage: ruby bench/bench_apps.rb webrick | webrick-direct | rails APP_DIR' unless
      %w[webrick webrick-direct].include?(app) || (app == 'rails' && root)
    @requests = Integer(ENV.fetch('REQUESTS', '100'))
    rounds = Integer(ENV.fetch('ROUNDS', '5'))
    abort 'Use positive REQUESTS and an odd positive ROUNDS' unless
      @requests.positive? && rounds.positive? && rounds.odd?

    if ENV['XPATH_WORKER']
      @mode = ENV['XPATH_WORKER']
      $LOAD_PATH.unshift(File.expand_path('../ext', __dir__)) if ENV['XPATH_BENCH_LOADER'] == '1'
      @profile = ENV['XPATH_PROFILE'] == '1'
      @results = {}
      app == 'rails' ? rails(root) : webrick(app == 'webrick-direct')
      require 'json'
      puts JSON.generate([@version, @results])
      return
    end

    require 'json'
    require 'rbconfig'
    STDOUT.sync = true
    puts "#{RUBY_DESCRIPTION}, #{rounds} rounds, #{@requests} requests per route"
    modes = ENV['XPATH_BENCH_LOADER'] == '1' ? %w[native loader] : %w[core native]
    samples = modes.to_h { |mode| [mode, []] }
    counts = {}
    # The separate call-count runs also warm the filesystem caches.
    (0..rounds).each do |round|
      samples.keys.rotate(round).each do |mode|
        env = { 'XPATH_WORKER' => mode, 'XPATH_PROFILE' => round.zero? ? '1' : '0' }
        output = IO.popen(env, [RbConfig.ruby, __FILE__, *ARGV], &:read)
        abort "Worker failed: #{output}" unless $?.success?
        version, data = JSON.parse(output.lines.last)
        if round.zero?
          counts[mode] = data
          puts "#{version} #{mode} calls: #{data}"
        else
          samples[mode] << data
          puts "Round #{round} #{mode} ms: #{data.transform_values { |n| n.round(4) }}"
        end
      end
    end

    labels = { 'core' => 'Core', 'native' => 'C', 'loader' => 'C + loader' }
    a, b = labels.values_at(*modes)
    puts "| Phase | #{a} ms | #{b} ms | #{a} / #{b} | #{a} calls | #{b} calls |"
    puts '|---|---:|---:|---:|---:|---:|'
    counts.fetch(modes.first).each_key do |phase|
      before, after = samples.values.map { |runs| runs.map { |run| run.fetch(phase) }.sort[rounds / 2] }
      puts format('| %s | %.4f | %.4f | %.2fx | %g | %g |', phase, before, after,
                  before / after, *counts.values.map { |count| count.fetch(phase) })
    end
  end
end

AppBench.run(*ARGV)
