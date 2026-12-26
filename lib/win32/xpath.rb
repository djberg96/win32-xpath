begin
  require 'win32/xpath.so'
rescue LoadError => error
  raise unless error.path == 'win32/xpath.so'

  require_relative 'xpath/ffi'
end
