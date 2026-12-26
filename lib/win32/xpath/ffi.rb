require 'ffi'

class File
  # Keep the optional fallback's Win32 bindings off File's public API.
  module XPath
    extend FFI::Library
    extend self

    ffi_lib :kernel32, :advapi32
    ffi_convention :stdcall

    attach_function :GetFullPathNameW, [:pointer, :uint32, :pointer, :pointer], :uint32
    attach_function :LookupAccountNameW, [:pointer, :pointer, :pointer, :pointer, :pointer, :pointer, :pointer], :bool
    attach_function :ConvertSidToStringSidA, [:pointer, :pointer], :bool
    attach_function :LocalFree, [:pointer], :pointer
    attach_function :RegGetValueW, [:intptr_t, :pointer, :pointer, :uint32, :pointer, :pointer, :pointer], :long

    HKEY_LOCAL_MACHINE = -0x7ffffffe # Sign-extended (LONG)0x80000002
    RRF_RT_REG_SZ = 0x02
    RRF_RT_REG_EXPAND_SZ = 0x04
    ERROR_MORE_DATA = 234
    MAX_PATH = 260
    DRIVE_OR_UNC = %r{\A(?:[a-zA-Z]:|//)}
    ROOT = %r{\A(?:[a-zA-Z]:|//[^/]+/[^/]+)}

    def expand_path(path, dir)
      path = File.path(path)
      dir = File.path(dir) unless dir.nil?
      if path.empty? && dir
        path = dir
        dir = nil
      end
      return Dir.pwd if path.empty?

      encoding = path.encoding
      path = normalize(path)
      if path.start_with?('~')
        path = expand_tilde(path)
      elsif dir && !dir.empty? && !DRIVE_OR_UNC.match?(path)
        base = normalize(dir)
        base = expand_tilde(base) if base.start_with?('~')
        path = path.start_with?('/') ? base[ROOT].to_s + path : File.join(base, path)
      end

      result = full_path(path).tr('\\', '/')
      result.sub!(%r{/+\z}, '') unless result == '//' || result.match?(%r{\A[A-Za-z]:/\z})
      result.sub!(%r{(?<=[^/])\.+\z}, '')
      result.encode(encoding, invalid: :replace, undef: :replace)
    end

    private

    def normalize(path)
      path.encode('UTF-8', invalid: :replace, undef: :replace).tr('\\', '/')
    end

    def wide(str)
      (str + "\0").encode('UTF-16LE')
    end

    def full_path(path)
      input = wide(path)
      capacity = MAX_PATH
      loop do
        buffer = FFI::MemoryPointer.new(:uint16, capacity)
        length = GetFullPathNameW(input, capacity, buffer, nil)
        raise SystemCallError.new('GetFullPathName', FFI::LastError.winapi_error) if length.zero?
        if length < capacity
          return buffer.read_bytes(length * 2).force_encoding('UTF-16LE').encode('UTF-8')
        end
        capacity = length
      end
    end

    def expand_tilde(path)
      user, _, suffix = path[1..-1].partition('/')
      home = normalize(user.empty? ? current_home : user_home(user))
      raise ArgumentError, 'non-absolute home' unless home.start_with?('/') || DRIVE_OR_UNC.match?(home)

      suffix.empty? ? home : File.join(home, suffix)
    end

    def current_home
      return ENV['HOME'] if ENV['HOME']
      return ENV['USERPROFILE'] if ENV['USERPROFILE']
      if ENV['HOMEDRIVE'] && ENV['HOMEPATH']
        return File.join(ENV['HOMEDRIVE'], ENV['HOMEPATH'])
      end

      raise ArgumentError, "couldn't find HOME environment -- expanding '~'"
    end

    def user_sid(user)
      sid = FFI::MemoryPointer.new(:char, 68) # SECURITY_MAX_SID_SIZE
      domain = FFI::MemoryPointer.new(:uint16, MAX_PATH)
      sid_size = FFI::MemoryPointer.new(:uint32).write_uint32(sid.size)
      domain_size = FFI::MemoryPointer.new(:uint32).write_uint32(MAX_PATH)
      use = FFI::MemoryPointer.new(:int)
      unless LookupAccountNameW(nil, wide(user), sid, sid_size, domain, domain_size, use)
        raise ArgumentError, "can't find user '#{user}'"
      end

      # A string SID contains only ASCII digits, hyphens and the letter S.
      pointer = FFI::MemoryPointer.new(:pointer)
      unless ConvertSidToStringSidA(sid, pointer)
        raise SystemCallError.new('ConvertSidToStringSid', FFI::LastError.winapi_error)
      end
      string = pointer.read_pointer
      begin
        string.read_string
      ensure
        LocalFree(string)
      end
    end

    def user_home(user)
      key = wide("SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\ProfileList\\#{user_sid(user)}")
      value = wide('ProfileImagePath')
      flags = RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ
      size = FFI::MemoryPointer.new(:uint32).write_uint32(MAX_PATH * 2)
      loop do
        buffer = FFI::MemoryPointer.new(:char, size.read_uint32)
        error = RegGetValueW(HKEY_LOCAL_MACHINE, key, value, flags, nil, buffer, size)
        next if error == ERROR_MORE_DATA
        raise Errno::ENOENT, "can't find home directory for user '#{user}'" unless error.zero?

        return buffer.read_bytes(size.read_uint32 - 2).force_encoding('UTF-16LE').encode('UTF-8')
      end
    end
  end
  private_constant :XPath

  def self.expand_path(path, dir = nil)
    XPath.expand_path(path, dir)
  end
end
