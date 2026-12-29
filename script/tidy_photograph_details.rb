# frozen_string_literal: true

# Takes the place out of one file, as a program of its own. A file can be made to
# be slow or to fill the memory, and then only this program ends, not the forum.
# PhotographDetailsExtension runs it:
#
#   ruby tidy_photograph_details.rb <file> <new file> <megabytes it may use>
#
# The new file is written only if there was something to take out.

from, to, megabytes = ARGV

# On top of the room that Ruby itself has taken, which the system counts in pages
# of 4096 bytes.
taken = File.read("/proc/self/statm").to_i * 4096
Process.setrlimit(Process::RLIMIT_AS, taken + megabytes.to_i * 1_000_000)
# When the time is up, the system ends the program, whatever it is doing.
trap("TERM", "SYSTEM_DEFAULT")

require "stringio"
require "zlib"
require_relative "../lib/discourse_npn_submissions/photograph_details"

bytes = File.binread(from)
cleaned = DiscourseNpnSubmissions::PhotographDetails.clean(bytes)
File.binwrite(to, cleaned) if cleaned != bytes
