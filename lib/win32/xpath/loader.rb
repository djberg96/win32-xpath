# frozen_string_literal: true

require 'win32/xpath'

module Win32XPath
  module Loader
    # Ruby 3.3 added the call site to the implicit filename of eval.
    ANONYMOUS_EVAL = RUBY_VERSION < '3.3' ? /\A\(eval\)\z/ : /\A\(eval at .*:\d+\)\z/

    # Leave path-like objects and Windows-specific spellings (short names,
    # streams) to Ruby. Only require needs to exclude $LOAD_PATH searches.
    def self.expandable_path(path, explicit: false)
      return unless String === path && path.instance_of?(String)
      return unless path.encoding.ascii_compatible?
      return if explicit && !path.start_with?('./', '../', '.\\', '..\\')
      return unless path.ascii_only? || (path.encoding == Encoding::UTF_8 && path.valid_encoding?)
      return if path.match?(%r{[:~\0]|[. /\\]\z})

      # The working directory may contain characters outside the console's
      # code page even when the supplied relative name is entirely ASCII.
      path.encoding == Encoding::UTF_8 ? path : path.encode(Encoding::UTF_8)
    end

    def self.feature(path)
      relative = expandable_path(path, explicit: true)
      return path unless relative
      return path unless relative.end_with?('.rb') || File.extname(relative).empty?

      # Only shorten repeat requires. Let Ruby choose between source and
      # native extensions on the first call, and retain its feature lock.
      candidate = File.expand_path(relative.end_with?('.rb') ? relative : "#{relative}.rb")
      # Search recently loaded files first without caching mutable state.
      $LOADED_FEATURES.rindex(candidate) ? candidate : path
    end

    def self.caller_feature(path, location)
      source = location&.absolute_path
      unless source
        # Command-line scripts and eval with an explicit filename can
        # supply a path without an absolute_path. Anonymous eval cannot.
        source = location&.path
        raise LoadError, 'cannot infer basepath' if !source || ANONYMOUS_EVAL.match?(source)

        return File.absolute_path(path, File.dirname(source))
      end

      base = File.dirname(source)
      # File.absolute_path keeps a leading tilde literal and handles
      # path-like objects and unusual Windows spellings as Ruby does.
      relative = expandable_path(path)
      relative ? File.expand_path(relative, base) : File.absolute_path(path, base)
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

    def require_relative(feature)
      # Calling Ruby's require_relative here would use this file as the base.
      location = Kernel.caller_locations(1, 1)&.first
      win32_xpath_original_require(Win32XPath::Loader.caller_feature(feature, location))
    end

    private :require, :require_relative if self == Kernel
  end
end
