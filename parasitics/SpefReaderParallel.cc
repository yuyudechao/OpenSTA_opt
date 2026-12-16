// OpenSTA, Static Timing Analyzer
// Copyright (c) 2026, Parallax Software, Inc.
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program. If not, see <https://www.gnu.org/licenses/>.
//
// The origin of this software must not be misrepresented; you must not
// claim that you wrote the original software.
//
// Altered source versions must be plainly marked as such, and must not be
// misrepresented as being the original software.
//
// This notice may not be removed or altered from any source distribution.

#include "SpefReaderPvt.hh"

#include <algorithm>
#include <exception>
#include <streambuf>
#include <stdexcept>
#include <typeinfo>
#include <vector>

#include "ConcreteNetwork.hh"
#include "ConcreteParasitics.hh"
#include "ConcreteParasiticsPvt.hh"
#include "DispatchQueue.hh"
#include "SdcNetwork.hh"

namespace sta {

// OpenROAD fork: workers run the serial grammar and can build private RC
// networks. Only the reader thread publishes them or emits diagnostics.
struct SpefRecord
{
  SpefOp op;
  int line;
  uint32_t id;
  float value;
  uint32_t first_size;
  uint32_t second_size;
};

struct SpefChunk
{
  int line;
  std::string text;
  std::string names;
  std::vector<SpefRecord> records;
  ConcreteParasiticNetworkMap networks;
  DynamicLatch ready;
  std::exception_ptr error;
  bool retry{false};
};

// Feed Flex an in-memory fragment. For a serial retry, continue on the same
// input stream after the prefetched bytes, including when the input is gzip.
class SpefBuffer : public std::streambuf
{
public:
  SpefBuffer(std::string &text,
             std::streambuf *tail = nullptr);

protected:
  int_type underflow() override;

private:
  std::streambuf *tail_;
  char buffer_[8192];
};

SpefBuffer::SpefBuffer(std::string &text,
                       std::streambuf *tail) :
  tail_(tail)
{
  setg(text.data(), text.data(), text.data() + text.size());
}

SpefBuffer::int_type
SpefBuffer::underflow()
{
  std::streamsize size = tail_ ? tail_->sgetn(buffer_, sizeof(buffer_)) : 0;
  if (size)
    setg(buffer_, buffer_, buffer_ + size);
  return size ? traits_type::to_int_type(*gptr()) : traits_type::eof();
}

struct SpefRetry {};

SpefReader::SpefReader(const SpefReader &reader,
                       SpefChunk &chunk) :
  StaState(&reader),
  chunk_(&chunk),
  filename_(reader.filename_),
  instance_(reader.instance_),
  pin_cap_included_(reader.pin_cap_included_),
  keep_coupling_caps_(reader.keep_coupling_caps_),
  coupling_cap_factor_(reader.coupling_cap_factor_),
  divider_(reader.divider_),
  delimiter_(reader.delimiter_),
  cap_scale_(reader.cap_scale_),
  res_scale_(reader.res_scale_),
  parasitics_(reader.parasitics_)
{
}

Parasitic *
SpefReader::makeChunkNetwork(const Net *net)
{
  auto [iter, inserted] = chunk_->networks.try_emplace(net, network_);
  if (!inserted)
    throw SpefRetry{};
  iter->second.clear(net, pin_cap_included_);
  return &iter->second;
}

void
SpefReader::requireSerial() const
{
  if (chunk_)
    throw SpefRetry{};
}

void
SpefReader::detailedOp(SpefOp op,
                       std::string_view first,
                       std::string_view second,
                       uint32_t id,
                       float value)
{
  if (chunk_) {
    chunk_->names.append(first);
    chunk_->names.append(second);
    chunk_->records.push_back({op, warnLine(), id, value,
                               static_cast<uint32_t>(first.size()),
                               static_cast<uint32_t>(second.size())});
  }
  else
    applyOp(op, first, second, id, value);
}

void
SpefReader::applyOp(SpefOp op,
                    std::string_view first,
                    std::string_view second,
                    uint32_t id,
                    float value)
{
  switch (op) {
  case SpefOp::net:
    net_ = findNet(first);
    break;
  case SpefOp::begin:
    dspfBegin(net_);
    break;
  case SpefOp::pin:
    findPin(first);
    break;
  case SpefOp::ground_cap:
    makeCapacitor(id, first, value);
    break;
  case SpefOp::coupling_cap:
    makeCapacitor(id, first, second, value);
    break;
  case SpefOp::resistor:
    makeResistor(id, first, second, value);
    break;
  case SpefOp::end:
    dspfFinish();
    break;
  default:
    throw std::logic_error("Unexpected SPEF operation");
  }
}

void
SpefReader::replay(const SpefChunk &chunk)
{
  std::string_view names(chunk.names);
  for (const SpefRecord &record : chunk.records) {
    replay_line_ = record.line;
    auto first = names.substr(0, record.first_size);
    names.remove_prefix(record.first_size);
    auto second = names.substr(0, record.second_size);
    names.remove_prefix(record.second_size);
    applyOp(record.op, first, second, record.id, record.value);
  }
  replay_line_ = 0;
}

// Keep the part after the last complete net as the next fragment's prefix.
static void
readChunk(std::istream &input,
          std::string &carry,
          int &line,
          SpefChunk &chunk)
{
  constexpr size_t block_size = 256 * 1024;
  chunk.networks.clear();
  chunk.names.clear();
  chunk.records.clear();
  chunk.retry = false;
  chunk.line = line;
  chunk.text.assign(carry);
  carry.clear();
  size_t boundary = std::string::npos;
  do {
    size_t offset = chunk.text.size();
    chunk.text.resize(offset + block_size);
    input.read(chunk.text.data() + offset, block_size);
    chunk.text.resize(offset + input.gcount());
    size_t pos = chunk.text.rfind("\n*END");
    while (pos != std::string::npos && boundary == std::string::npos) {
      auto suffix = std::string_view(chunk.text).substr(pos + 5);
      if (suffix.starts_with('\n'))
        boundary = pos + 6;
      else if (suffix.starts_with("\r\n"))
        boundary = pos + 7;
      else
        pos = pos ? chunk.text.rfind("\n*END", pos - 1) : std::string::npos;
    }
  } while (input && boundary == std::string::npos && chunk.line == 1
           && chunk.text.size() < 8 * 1024 * 1024);
  if (input && boundary != std::string::npos) {
    carry.assign(chunk.text, boundary);
    chunk.text.resize(boundary);
  }
  else if (input)
    chunk.retry = true;
  chunk.retry |= chunk.text.find('\0') != std::string::npos || input.bad();
  line += std::count(chunk.text.begin(), chunk.text.end(), '\n');
}

// Protect the first (unsplit-grammar) parse from a candidate *END appearing
// inside a multiline literal. Workers can always retry their own fragments.
static bool
headerBoundarySafe(std::string_view text)
{
  bool safe = text.find("/*") == std::string_view::npos
              && text.find("//") == std::string_view::npos
              && text.find("\\\"") == std::string_view::npos;
  size_t quote = text.find('"');
  while (safe && quote != std::string_view::npos) {
    size_t close = text.find_first_of("\"\n", quote + 1);
    safe = close != std::string_view::npos && text[close] == '"';
    if (safe)
      quote = text.find('"', close + 1);
  }
  return safe;
}

void
SpefReader::parseChunk(SpefChunk &chunk) const
{
  try {
    SpefReader reader(*this, chunk);
    SpefBuffer buffer(chunk.text);
    std::istream stream(&buffer);
    chunk.retry = !reader.parseStream(stream, chunk.line, true);
    // Only the standalone implementation has read-only network lookups
    // and per-network device storage. Preserve serial tracing and reduction.
    if (!chunk.retry && !reduce_ && !trace_lookups_ && name_map_.empty()
        && typeid(*network_) == typeid(ConcreteNetwork)
        && typeid(*sdc_network_) == typeid(SdcNetwork)
        && typeid(*parasitics_) == typeid(ConcreteParasitics)) {
      try {
        reader.replay(chunk);
      }
      catch (...) {
        // Replay duplicate nets, diagnostics and lookup errors in input order.
        chunk.networks.clear();
      }
    }
  }
  catch (const SpefRetry &) {
    chunk.retry = true;
  }
  catch (...) {
    chunk.error = std::current_exception();
  }
}

bool
SpefReader::readParallel(std::istream &input)
{
  int line = 1;
  std::string carry;
  SpefChunk header;
  readChunk(input, carry, line, header);
  bool serial = header.retry || !input || !headerBoundarySafe(header.text);
  if (serial)
    header.text.append(carry);
  SpefBuffer prefix(header.text, serial ? input.rdbuf() : nullptr);
  std::istream stream(&prefix);
  bool success = parseStream(stream, 1, false);
  if (success && !serial) {
    size_t workers = std::min<size_t>(threadCount(), 16);
    std::vector<SpefChunk> chunks(workers);
    size_t submitted = 0;
    size_t consumed = 0;
    bool at_end = false;
    try {
      while (success && (!at_end || consumed < submitted)) {
        while (!at_end && submitted - consumed < workers) {
          if (carry.empty() && input.peek() == std::istream::traits_type::eof())
            at_end = true;
          else {
            SpefChunk &chunk = chunks[submitted++ % workers];
            readChunk(input, carry, line, chunk);
            at_end = chunk.retry;
            if (!at_end) {
              chunk.ready.countUp();
              dispatch_queue_->dispatch([this, &chunk](int) {
                parseChunk(chunk);
                chunk.ready.countDown();
              });
            }
          }
        }
        if (consumed < submitted) {
          SpefChunk &chunk = chunks[consumed++ % workers];
          chunk.ready.wait();
          if (chunk.error)
            std::rethrow_exception(chunk.error);
          if (chunk.retry) {
            dispatch_queue_->finishTasks();
            while (consumed < submitted)
              chunk.text.append(chunks[consumed++ % workers].text);
            chunk.text.append(carry);
            SpefBuffer tail(chunk.text, input.rdbuf());
            std::istream remaining(&tail);
            success = parseStream(remaining, chunk.line, true);
            at_end = true;
          }
          else if (chunk.networks.empty()
                   || !static_cast<ConcreteParasitics *>(parasitics_)
                         ->mergeNetworks(chunk.networks))
            replay(chunk);
        }
      }
      dispatch_queue_->finishTasks();
    }
    catch (...) {
      dispatch_queue_->finishTasks();
      throw;
    }
  }
  return success;
}

} // namespace sta
