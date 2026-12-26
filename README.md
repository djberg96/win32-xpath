## Description
`win32-xpath` replaces Ruby's `File.expand_path` on Windows with a native C
implementation that also supports `~user` expansion.

## Installation
`gem install win32-xpath`

Installation builds the native C extension and requires a Windows C toolchain
such as RubyInstaller with Devkit.

## Adding the Trusted Cert
`gem cert --add <(curl -Ls https://raw.githubusercontent.com/djberg96/win32-xpath/main/certs/djberg96_pub.pem)`

## Synopsis
```ruby
require 'win32/xpath'

# That's it, you are now using this library when you call File.expand_path
```

## Features
* Native Windows path expansion.
* Support for ~user expansion.

## Why it matters
As I recall, the idea for this gem came from a ruby-talk post about why
WEBrick was slow on Windows. The surprising part was how much time the
profiler seemed to attribute to `File.expand_path`.

WEBrick used `File.expand_path` to normalize request paths. In a related
[2012 ruby-core discussion](https://redmine.ruby-lang.org/issues/6836),
Luis Lavena described how the cost of expanding paths on Windows could
also add up when an application loaded hundreds of files at startup.

Even a few microseconds per call can matter in a loop. In our
[Windows benchmarks](bench/RESULTS.md), expanding `foo/bar` 100,000 times
took about 1.16 seconds with core Ruby and 42 milliseconds with this gem.

The gem replaces the Ruby method `File.expand_path`. MRI can also expand
paths directly in C, including during `require` and `load`. Those calls
bypass the Ruby method, even if you load the gem before your application.

If your application spends little time in `File.expand_path`, you may see
no noticeable speedup. Time a typical workload with and without the gem
to see how much difference it makes.

## Experimental loader
To try the Ruby wrappers for `require` and `require_relative`, use

```ruby
require 'win32/xpath/loader'
```

This also loads the C extension. The wrappers affect the entire process.
The usual `require 'win32/xpath'` leaves Ruby's loader alone.

Repeated calls such as `require './lib/example'` can be faster. The wrapper
expands the path and passes the absolute filename to Ruby if the corresponding
`.rb` file is already in `$LOADED_FEATURES`. Ruby still decides whether to
execute the file. The lookup can take longer as more files are loaded.

Feature names such as `require 'json'` and absolute paths pass through
unchanged with some wrapper overhead.

For `require_relative 'example'`, the wrapper expands the path from the
calling file's directory and passes it to Ruby's original `require`.
Repeated calls can be faster. The first call still has to read and execute
the file. A leading `~` stays literal, just as it does in Ruby's
`require_relative`. The loader leaves `load` untouched.

## Development
From a source checkout, run `bundle exec rake` to build the C extension and run
the specs. Run `bundle exec rake bench` to compare core Ruby with the C extension.
See the [path benchmarks](bench/RESULTS.md) and the
[WEBrick benchmarks](bench/RESULTS.md#application-benchmarks).

After building, run `ruby -Iext -Ilib bench/bench_loader.rb` to time the
experimental loader. Set `XPATH_BENCH_LOADER=1` when running
`bench/bench_apps.rb` to compare the C extension alone with the extension
plus the wrappers.

## Known Issues
* This library does not support drive-current paths for the 2nd argument.
* This library does not support alt-stream name autocorrection.
* This library does not convert short paths to long paths.
* The extension preserves the case you type. Core Ruby on Windows may use
  the on-disk spelling of an existing file or directory instead.

It is very unlikely you will ever be affected by any of these things.
Drive-current paths are a relic of DOS 1.0, but even so this library
will handle them in the first argument.

I don't support alt-stream mangling because I don't believe it's the
job of this method to peform autocorrection. Even in MRI it only works
for the default $DATA stream, and then only for a certain type of
syntax error. I do not know when or why it was added.

Failure to convert short paths to long paths is irrelevant since that
has nothing to do with relative versus absolute paths.

If you discover any other issues, please report them on the project
page at https://github.com/djberg96/win32-xpath.

## Mingw and Devkit
Make sure you have a recent version of the Devkit installed if you're
using the one-click installer. If you see this warning then you need
to upgrade your Devkit.

`"implicit declaration of function 'ConvertSidToStringSidW'"`

## Acknowledgements
Park Heesob for encoding advice and help.

## License
Apache-2.0

## Copyright
(C) 2003-2026 Daniel J. Berger, All Rights Reserved
    
## Warranty
This package is provided "as is" and without any express or
implied warranties, including, without limitation, the implied
warranties of merchantability and fitness for a particular purpose.

## Author
Daniel Berger
