require 'mkmf'

abort 'advapi32 is required' unless have_library('advapi32')
create_makefile('win32/xpath', 'win32')
