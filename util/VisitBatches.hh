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

#pragma once

#include <algorithm>
#include <atomic>
#include <cstddef>
#include <exception>
#include <mutex>
#include <vector>

#include "DispatchQueue.hh"

namespace sta {

// OpenROAD fork: the caller shares work with the dispatch queue. Each worker
// owns one scratch slot, including slot zero for the caller.
template <typename Visit>
static void
visitBatches(DispatchQueue *queue,
             size_t thread_count,
             size_t count,
             Visit visit)
{
  std::atomic<size_t> next{0};
  std::exception_ptr error;
  std::mutex error_lock;
  auto work = [&](size_t worker) {
    try {
      for (size_t i = next.fetch_add(1, std::memory_order_relaxed); i < count;
           i = next.fetch_add(1, std::memory_order_relaxed))
        visit(i, worker);
    }
    catch (...) {
      std::lock_guard lock(error_lock);
      error = std::current_exception();
      next.store(count, std::memory_order_relaxed);
    }
  };
  try {
    for (size_t i = 1; i < std::min(count, thread_count); i++)
      queue->dispatch([&, i](size_t) { work(i); });
  }
  catch (...) {
    queue->finishTasks();
    throw;
  }
  work(0);
  queue->finishTasks();
  if (error)
    std::rethrow_exception(error);
}

// Bound temporary storage and preserve the serial order of side effects.
// This also keeps floating-point reductions independent of the thread count.
template <typename Result, typename Items, typename Compute, typename Save>
static void
visitInOrder(DispatchQueue *queue,
             size_t thread_count,
             const Items &items,
             Compute compute,
             Save save)
{
  if (thread_count <= 1 || items.size() < 256) {
    Result result{};
    for (auto item : items) {
      compute(item, result, 0);
      save(item, result);
    }
  }
  else {
    constexpr size_t batch_size = 32;
    size_t capacity = std::min<size_t>(8192, items.size());
    std::vector<Result> results(capacity);
    std::vector<typename Items::value_type> group(capacity);
    auto it = items.begin();
    while (it != items.end()) {
      size_t count = 0;
      while (it != items.end() && count < capacity)
        group[count++] = *it++;
      auto run = [&](size_t batch, size_t worker) {
        size_t end = std::min(count, (batch + 1) * batch_size);
        for (size_t i = batch * batch_size; i < end; i++)
          compute(group[i], results[i], worker);
      };
      visitBatches(queue, thread_count, (count + batch_size - 1) / batch_size, run);
      for (size_t i = 0; i < count; i++)
        save(group[i], results[i]);
    }
  }
}

} // namespace sta
