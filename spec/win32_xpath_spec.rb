require 'rspec'
require 'win32/xpath'
require 'etc'

RSpec.describe 'win32-xpath' do
  let(:login) { Etc.getlogin }
  let!(:env) { %w[HOME USERPROFILE HOMEDRIVE HOMEPATH].to_h { |key| [key, ENV[key]] } }

  before do
    @pwd = Dir.pwd
    @tmp = 'C:/Temp'
    @root =  'C:/'
    @drive = Dir.pwd[0,2]
    @home = (env['USERPROFILE'] || Dir.home).tr('\\', '/')
    @unc = "//foo/bar"
    ENV['HOME'] = @home
  end

  after do
    ENV.update(env)
  end

  example "converts an empty pathname into absolute current pathname" do
    expect(File.expand_path('')).to eq(@pwd)
  end

  example "reflects directory changes immediately for empty paths" do
    expect(File.expand_path('')).to eq(@pwd)
    Dir.chdir('spec') do
      expect(File.expand_path('')).to eq(Dir.pwd)
      expect(File.expand_path('', '')).to eq(Dir.pwd)
    end
    expect(File.expand_path('')).to eq(@pwd)
  end

  example "converts '.' into absolute pathname using current directory" do
    expect(File.expand_path('.')).to eq(@pwd)
  end

  example "converts relative path into absolute pathname using current directory" do
    expect(File.expand_path('foo')).to eq(File.join(@pwd, 'foo'))
  end

  example "converts relative path into absolute pathname ignoring nil dir" do
    expect(File.expand_path('foo', nil)).to eq(File.join(@pwd, 'foo'))
  end

  example "converts relative path and directory into the expected absolute pathname" do
    expect(File.expand_path('foo', 'bar')).to eq(File.join(@pwd, 'bar', 'foo'))
    expect(File.expand_path('foo', '')).to eq(File.join(@pwd, 'foo'))
  end

  example "resolves parent components against plain and tilde directories" do
    expect(File.expand_path('..', 'C:/Temp/subdir')).to eq(@tmp)
    expect(File.expand_path('../', 'C:/Temp/subdir')).to eq(@tmp)
    expect(File.expand_path('../../test', 'C:/Temp/sub1/sub2')).to eq('C:/Temp/test')
    expect(File.expand_path('../test', '~/Projects')).to eq("#{@home}/test")
    expect(File.expand_path('.', '~/')).to eq(@home)
  end

  example "normalizes mixed separators and leaves frozen inputs untouched" do
    path = 'docs\./file'.freeze
    dir = 'C:\temp/projects'.freeze
    expect(File.expand_path(path, dir)).to eq('C:/temp/projects/docs/file')
    expect(File.expand_path('~\Documents')).to eq("#{@home}/Documents")
  end

  example "converts relative edge case pathnames into absolute pathnames" do
    expect(File.expand_path('a.')).to eq(File.join(@pwd, 'a'))
    expect(File.expand_path('.a')).to eq(File.join(@pwd, '.a'))
    expect(File.expand_path('..a')).to eq(File.join(@pwd, '..a'))
    expect(File.expand_path('a../b')).to eq(File.join(@pwd, 'a../b'))
  end

  example "converts a double dot pathname into the expected absolute pathname" do
    expect( File.expand_path('a..')).to eq(File.join(@pwd, 'a'))
  end

  example "converts a pathname to an absolute pathname using a complete path" do
    expect(File.expand_path('', @tmp)).to eq(@tmp)
    expect(File.expand_path('a', @tmp)).to eq(File.join(@tmp, 'a'))
    expect(File.expand_path('../a', "#{@tmp}/xxx")).to eq(File.join(@tmp, 'a'))
    expect(File.expand_path('.', @root)).to eq(@root)
  end

  example "ignores supplied dir if path contains a drive letter" do
    expect(File.expand_path(@root, "D:/")).to eq(@root)
  end

  example "does not resolve an unused directory for an absolute path" do
    ENV['HOME'] = 'relative'
    expect(File.expand_path('C:/file', '~')).to eq('C:/file')
    expect(File.expand_path('//server/share/file', '~')).to eq('//server/share/file')
  end

  example "resolves rooted paths on the supplied drive or share" do
    expect(File.expand_path('/foo', 'D:/bar')).to eq('D:/foo')
    expect(File.expand_path('\foo', '//server/share/bar')).to eq('//server/share/foo')
  end

  example "removes trailing slashes from absolute path" do
    expect(File.expand_path("#{@root}foo/")).to eq(File.join(@root, 'foo'))
    expect(File.expand_path("#{@root}foo.rb/")).to eq(File.join(@root, 'foo.rb'))
  end

  example "removes trailing slashes from relative path" do
    expect(File.expand_path("foo/")).to eq(File.join(@pwd, 'foo'))
    expect(File.expand_path("foo//")).to eq(File.join(@pwd, 'foo'))
    expect(File.expand_path("foo\\\\\\")).to eq(File.join(@pwd, 'foo'))
  end

  example "removes trailing spaces from absolute path" do
    expect(File.expand_path("#{@root}foo  ")).to eq(File.join(@root, 'foo'))
  end

  example "removes trailing dots from absolute path" do
    expect(File.expand_path("#{@root}a.")).to eq(File.join(@root, 'a'))
  end

  example "converts a pathname with a drive letter but no slash" do
    expect(File.expand_path("c:")).to match(/\Ac:\//i)
  end

  example "converts a pathname with a drive letter ignoring different drive dir" do
    expect(File.expand_path("c:foo", "d:/bar")).to match(/\Ac:\//i)
  end

  example "converts a pathname which starts with a slash using current drive" do
    expect(File.expand_path('/foo')).to match(/\A#{@drive}\/foo\z/i)
  end

  example "converts a pathname to an absolute pathname using tilde as base" do
    expect(File.expand_path('~')).to eq(@home)
    expect(File.expand_path('~/foo')).to eq("#{@home}/foo")
    expect(File.expand_path('~/.foo')).to eq("#{@home}/.foo")
  end

  example "converts a pathname to an absolute pathname using tilde for UNC path" do
    ENV['HOME'] = @unc
    expect(File.expand_path('~')).to eq(@unc)
  end

  example "converts a tilde to path if used for dir argument" do
    expect(File.expand_path('', '~')).to eq(@home)
    expect(File.expand_path('', '~/foo')).to eq("#{@home}/foo")
    expect(File.expand_path('foo', '~')).to eq("#{@home}/foo")
  end

  example "uses the current home on repeated calls" do
    1000.times { expect(File.expand_path('~/test/path')).to eq("#{@home}/test/path") }
    ENV['HOME'] = 'D:\other'
    expect(File.expand_path('~/test/path')).to eq('D:/other/test/path')
    ENV['HOME'] = nil
    ENV['USERPROFILE'] = 'D:\profile'
    expect(File.expand_path('~')).to eq('D:/profile')
  end

  example "doesn't attempt to expand a tilde unless it's the first character" do
    expect(File.expand_path("C:/Progra~1")).to eq("C:/Progra~1")
    expect(File.expand_path("C:/Progra~1", "C:/Progra~1")).to eq("C:/Progra~1")
  end

  example "does not modify a HOME string argument" do
    str = "~/a"
    expect(File.expand_path(str)).to eq("#{@home}/a")
    expect(str).to eq("~/a")
  end

  example "defaults to HOMEDRIVE + HOMEPATH if HOME or USERPROFILE are nil" do
    ENV['HOME'] = nil
    ENV['USERPROFILE'] = nil
    ENV['HOMEDRIVE'] = "C:"
    ENV['HOMEPATH'] = "\\Users\\foo"
    expect(File.expand_path("~/bar")).to eq("C:/Users/foo/bar")
  end

  example "raises ArgumentError when HOME is nil" do
    ENV['HOME'] = nil
    ENV['USERPROFILE'] = nil
    ENV['HOMEDRIVE'] = nil
    expect{ File.expand_path('~') }.to raise_error(ArgumentError)
  end

  example "raises ArgumentError if HOME is relative" do
    ENV['HOME'] = 'whatever'
    expect{ File.expand_path('~') }.to raise_error(ArgumentError)
  end

  example "HOME is ignored if valid user is explicit" do
    ENV['HOME'] = 'whatever'
    expect(File.expand_path("~#{login}")).to eq(@home)
  end

  example "raises an ArgumentError if a bogus username is supplied" do
    expect{ File.expand_path('~anything') }.to raise_error(ArgumentError, "can't find user 'anything'")
  end

  example "raises ENOENT if the account exists but does not have a home directory" do
    expect{ File.expand_path('~Guest') }.to raise_error(Errno::ENOENT)
  end

  example "converts a tilde plus username as expected" do
    expect(File.expand_path("~#{login}")).to eq(@home)
    expect(File.expand_path("~#{login}/foo")).to eq("#{@home}/foo")
    expect(File.expand_path('foo', "~#{login}/docs")).to eq("#{@home}/docs/foo")
  end

  example "raises a TypeError if not passed a string" do
    expect{ File.expand_path(1) }.to raise_error(TypeError)
    expect{ File.expand_path(nil) }.to raise_error(TypeError)
    expect{ File.expand_path(true) }.to raise_error(TypeError)
    expect{ File.expand_path('foo', false) }.to raise_error(TypeError)
  end

  example "rejects embedded nulls in either argument" do
    expect { File.expand_path("a\0b") }.to raise_error(ArgumentError)
    expect { File.expand_path('file', "a\0b") }.to raise_error(ArgumentError)
  end

  example "canonicalizes absolute path" do
    expect(File.expand_path("C:/./dir")).to eq("C:/dir")
  end

  example "does not modify its argument" do
    str = "./a/b/../c"
    expect(File.expand_path(str, @home)).to eq("#{@home}/a/c")
    expect(str).to eq("./a/b/../c")
  end

  example "accepts objects that have a to_path method" do
    klass = Class.new{ def to_path; "a/b/c"; end }
    obj = klass.new
    expect(File.expand_path(obj)).to eq("#{@pwd}/a/b/c")
  end

  example "accepts objects that have a to_path method for relative dir argument" do
    klass = Class.new{ def to_path; "bar"; end }
    obj = klass.new
    expect(File.expand_path('foo', obj)).to eq("#{@pwd}/bar/foo")
  end

  example "works with unicode characters" do
    expect( File.expand_path("Ελλάσ")).to eq("#{@pwd}/Ελλάσ")
    expect(File.expand_path('日本語/📁', 'C:/café')).to eq('C:/café/日本語/📁')
  end

  example "preserves a non-UTF-8 path encoding" do
    path = 'café'.encode('Windows-1252')
    result = File.expand_path(path, 'C:/test')
    expect(result.encoding).to eq(path.encoding)
    expect(result.encode('UTF-8')).to eq('C:/test/café')
  end

  # The +1 below is for the slash trailing @pwd that's appended.
  example "handles paths longer than 260 (MAX_PATH) characters" do
    expect{ File.expand_path("a" * 261) }.not_to raise_error
    expect{ File.expand_path("a" * 1024) }.not_to raise_error
    expect(File.expand_path("a" * 1024).size).to eq(@pwd.size + 1024 + 1)
  end

  example "handles long suffixes, directories and home values without truncation" do
    path = 'a' * 1024
    expect(File.expand_path("~/#{path}")).to eq("#{@home}/#{path}")
    expect(File.expand_path(path, @tmp)).to eq("#{@tmp}/#{path}")
    expect(File.expand_path(path, "~/#{path}")).to eq("#{@home}/#{path}/#{path}")
    expect(File.expand_path(path, "#{@tmp}/#{path}")).to eq("#{@tmp}/#{path}/#{path}")
    ENV['HOME'] = "#{@tmp}/#{path}"
    expect(File.expand_path('~/dir')).to eq("#{@tmp}/#{path}/dir")
  end
end
