package ytdlp

import "base:runtime"
import "core:mem"

// An allocator that fails after a fixed number of allocations and counts the
// blocks that are still alive. Used to prove that error paths do not leak.
@(private = "file")
_unused :: proc() {}

Failing_Allocator :: struct {
	budget:  int,
	live:    int,
	backing: runtime.Allocator,
}

failing_allocator :: proc(state: ^Failing_Allocator) -> runtime.Allocator {
	return runtime.Allocator{procedure = failing_allocator_proc, data = state}
}

failing_allocator_proc :: proc(
	allocator_data: rawptr,
	mode: runtime.Allocator_Mode,
	size, alignment: int,
	old_memory: rawptr,
	old_size: int,
	loc := #caller_location,
) -> (
	[]byte,
	runtime.Allocator_Error,
) {
	state := (^Failing_Allocator)(allocator_data)
	switch mode {
	case .Alloc, .Alloc_Non_Zeroed:
		if state.budget <= 0 {
			return nil, .Out_Of_Memory
		}
		state.budget -= 1
		data, err := state.backing.procedure(state.backing.data, mode, size, alignment, old_memory, old_size, loc)
		if err == nil {
			state.live += 1
		}
		return data, err
	case .Resize, .Resize_Non_Zeroed:
		if old_memory == nil {
			if state.budget <= 0 {
				return nil, .Out_Of_Memory
			}
			state.budget -= 1
			data, err := state.backing.procedure(state.backing.data, mode, size, alignment, old_memory, old_size, loc)
			if err == nil {
				state.live += 1
			}
			return data, err
		}
		if state.budget <= 0 {
			return nil, .Out_Of_Memory
		}
		state.budget -= 1
		return state.backing.procedure(state.backing.data, mode, size, alignment, old_memory, old_size, loc)
	case .Free:
		if old_memory != nil {
			state.live -= 1
		}
		return state.backing.procedure(state.backing.data, mode, size, alignment, old_memory, old_size, loc)
	case .Free_All:
		return nil, .Mode_Not_Implemented
	case .Query_Features:
		set := (^mem.Allocator_Mode_Set)(old_memory)
		if set != nil {
			set^ = {.Alloc, .Alloc_Non_Zeroed, .Free, .Resize, .Resize_Non_Zeroed, .Query_Features}
		}
		return nil, nil
	case .Query_Info:
		return nil, .Mode_Not_Implemented
	}
	return nil, .Mode_Not_Implemented
}
