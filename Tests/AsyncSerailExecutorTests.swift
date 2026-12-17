import Foundation
import XCTest
@testable import AsyncBluetooth

class AsyncSerailExecutorTests: XCTestCase {
    
    class State {
        class TaskState {
            var executed = false
            var isComplete = false
        }
        var taskStates: [TaskState] = []
    }
    
    func testExecutesTasksSerially() async {
        let state = State()
        let queue = AsyncSerialExecutor<Void>()
        
        let task1 = Self.enqueueTask(on: queue, state: state) {
            Task {
                XCTAssert(state.taskStates[0].executed)
                XCTAssert(!state.taskStates[1].executed)

                try await queue.setWorkCompletedWithResult(.success(()))
            }
        }
        Self.enqueueTask(on: queue, state: state)
        
        XCTAssert(!state.taskStates[0].executed)
        XCTAssert(!state.taskStates[1].executed)
        
        await _ = task1.result

        XCTAssert(state.taskStates[0].executed)
        XCTAssert(state.taskStates[1].executed)
    }
    
    func testCanceledTasksDontExecute() async throws {
        let state = State()
        let queue = AsyncSerialExecutor<Void>()
        
        let task1 = Self.enqueueTask(on: queue, state: state) {
            Task {
                try await queue.setWorkCompletedWithResult(.success(()))
            }
        }
        let task2 = Self.enqueueTask(on: queue, state: state)

        task2.cancel()

        await _ = task1.result
        await _ = task2.result
        
        XCTAssert(state.taskStates[0].executed)
        XCTAssert(state.taskStates[0].isComplete)
        
        XCTAssert(!state.taskStates[1].executed)
        XCTAssert(state.taskStates[1].isComplete)
    }
    
    func testCanceledTasksContinueExecutingNextTask() async throws {
        let state = State()
        let queue = AsyncSerialExecutor<Void>()
        
        Self.enqueueTask(on: queue, state: state) {
            Task {
                try await queue.setWorkCompletedWithResult(.success(()))
            }
        }
        let task2 = Self.enqueueTask(on: queue, state: state)
        let task3Executed = expectation(description: "task 3 executed")
        Self.enqueueTask(on: queue, state: state) {
            task3Executed.fulfill()
        }

        task2.cancel()

        await _ = task2.result
        await fulfillment(of: [task3Executed], timeout: 2)

        XCTAssert(!state.taskStates[1].executed)
        XCTAssert(state.taskStates[1].isComplete)
        
        XCTAssert(state.taskStates[2].executed)
        XCTAssert(!state.taskStates[2].isComplete)
    }

    /// A GATT call whose link is gone may never complete. Work queued behind it must still be cancelable.
    func testCanceledTaskEndsWhileWorkAheadOfItNeverCompletes() async {
        let state = State()
        let queue = AsyncSerialExecutor<Void>()

        let stuckStarted = expectation(description: "stuck work started")
        Self.enqueueTask(on: queue, state: state) {
            stuckStarted.fulfill()
        }
        await fulfillment(of: [stuckStarted], timeout: 2)

        let task2 = Self.enqueueTask(on: queue, state: state)
        let task2Ended = expectation(description: "canceled work ended")
        Task {
            _ = await task2.result
            task2Ended.fulfill()
        }
        // Let the work reach the queue before canceling it.
        try? await Task.sleep(nanoseconds: 100_000_000)
        task2.cancel()

        await fulfillment(of: [task2Ended], timeout: 2)
        XCTAssert(!state.taskStates[1].executed)
        XCTAssert(!state.taskStates[0].isComplete)
    }

    
    @discardableResult
    private static func enqueueTask(
        on queue: AsyncSerialExecutor<Void>,
        state: State,
        block: (() -> Void)? = nil
    ) -> Task<Void, Error> {
        let taskState = State.TaskState()
        state.taskStates.append(taskState)
        
        return Task {
            try? await queue.enqueue {
                taskState.executed = true
                block?()
            }
            taskState.isComplete = true
        }
    }
}
