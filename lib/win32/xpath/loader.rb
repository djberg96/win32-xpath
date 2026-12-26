# frozen_string_literal: true

require 'win32/xpath'

module Win32XPath
  module Loader
    # Leave $LOAD_PATH searches, path-like objects and Windows-specific
    # spellings (short names, streams) to the original loader.
    def self.relative_path(path)
      return unless String === path && path.instance_of?(String)
      return unless path.encoding.ascii_compatible? && path.start_with?('./', '../', '.\\', '..\\')
      return unless path.ascii_only? || (path.encoding == Encoding::UTF_8 && path.valid_encoding?)
      return if path.match?(%r{[:~\0]|[. /\\]\z})

      # The working directory may contain characters outside the console's
      # code page even when the supplied relative name is entirely ASCII.
      path.encoding == Encoding::UTF_8 ? path : path.encode(Encoding::UTF_8)
    end

    def self.feature(path)
      relative = relative_path(path)
      return path unless relative
      return path unless relative.end_with?('.rb') || File.extname(relative).empty?

      # Only shorten repeat requires. Let Ruby choose between source and
      # native extensions on the first call, and retain its feature lock.
      candidate = File.expand_path(relative.end_with?('.rb') ? relative : "#{relative}.rb")
      # Search recently loaded files first without caching mutable state.
      $LOADED_FEATURES.rindex(candidate) ? candidate : path
    end
  end
end

# Other loaders may alias require after us. A prepended wrapper would be
# captured by that alias and could re-enter itself through super.
[Kernel, Kernel.singleton_class].each do |target|
  target.module_eval do
    next if private_instance_methods(false).include?(:win32_xpath_original_require)

    alias_method :win32_xpath_original_require, :require
    private :win32_xpath_original_require

    def require(feature)
      win32_xpath_original_require(Win32XPath::Loader.feature(feature))
    end

    private :require if self == Kernel
  end
end
