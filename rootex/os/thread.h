#pragma once

#include "common/common.h"

#include <condition_variable>
#include <deque>
#include <thread>

/// Defines jobs to be run on threads.
class Task
{
public:
	Function<void()> m_ExecutionTask;

	Task(const Function<void()>& executionTask);
	Task(const Task&) = default;
	~Task() = default;

	void execute();
};

/// Interface for spawning and maintenance of threads.
class ThreadPool
{
	Vector<std::thread> m_Workers;
	std::deque<Ref<Task>> m_Tasks;

	mutable Mutex m_Mutex;
	std::condition_variable m_WorkAvailable;
	mutable std::condition_variable m_AllDone;
	/// Tasks queued or currently executing. Guarded by m_Mutex.
	size_t m_UnfinishedTasks = 0;
	bool m_IsStopping = false;

	void workerLoop();
	void runTask(Task& task);

public:
	ThreadPool();
	ThreadPool(ThreadPool&) = delete;
	~ThreadPool();

	/// To submit a job to the jobs queue. Does not wait for the jobs to run.
	void submit(Vector<Ref<Task>>& tasks);

	/// Returns true if all tasks have been completed
	bool isCompleted() const;
	/// Returns when all the tasks have been completed. Must not be called from inside a task.
	void join() const;
};
