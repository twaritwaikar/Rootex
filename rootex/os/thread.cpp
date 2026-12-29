#include "thread.h"

#include <objbase.h>

#include "Tracy/Tracy.hpp"

Task::Task(const Function<void()>& executionTask)
    : m_ExecutionTask(executionTask)
{
}

void Task::execute()
{
	m_ExecutionTask();
}

ThreadPool::ThreadPool()
{
	// Leave a core for the main thread. hardware_concurrency() may return 0.
	const unsigned int workerCount = std::max(2u, std::thread::hardware_concurrency()) - 1;
	for (unsigned int i = 0; i < workerCount; i++)
	{
		m_Workers.emplace_back(&ThreadPool::workerLoop, this);
	}
}

ThreadPool::~ThreadPool()
{
	{
		std::lock_guard<Mutex> lock(m_Mutex);
		m_IsStopping = true;
	}
	m_WorkAvailable.notify_all();

	// Workers drain the queue before exiting
	for (auto& worker : m_Workers)
	{
		worker.join();
	}
}

void ThreadPool::workerLoop()
{
	// WIC (used for texture loading) needs COM on every thread that calls it
	const HRESULT comResult = CoInitializeEx(nullptr, COINIT_MULTITHREADED);

	while (true)
	{
		Ref<Task> task;
		{
			std::unique_lock<Mutex> lock(m_Mutex);
			m_WorkAvailable.wait(lock, [this]() { return m_IsStopping || !m_Tasks.empty(); });
			if (m_Tasks.empty())
			{
				break;
			}
			task = std::move(m_Tasks.front());
			m_Tasks.pop_front();
		}

		runTask(*task);
		// Release captured state before the task counts as finished
		task.reset();

		{
			std::lock_guard<Mutex> lock(m_Mutex);
			if (--m_UnfinishedTasks == 0)
			{
				m_AllDone.notify_all();
			}
		}
	}

	if (SUCCEEDED(comResult))
	{
		CoUninitialize();
	}
}

void ThreadPool::runTask(Task& task)
{
	ZoneScoped;
	// An exception escaping a thread would terminate the process
	try
	{
		task.execute();
	}
	catch (const std::exception& e)
	{
		ERR("Task threw an exception: " + String(e.what()));
	}
	catch (...)
	{
		ERR("Task threw an unknown exception");
	}
}

void ThreadPool::submit(Vector<Ref<Task>>& tasks)
{
	if (tasks.empty())
	{
		return;
	}

	{
		std::lock_guard<Mutex> lock(m_Mutex);
		m_Tasks.insert(m_Tasks.end(), tasks.begin(), tasks.end());
		m_UnfinishedTasks += tasks.size();
	}
	m_WorkAvailable.notify_all();
}

bool ThreadPool::isCompleted() const
{
	std::lock_guard<Mutex> lock(m_Mutex);
	return m_UnfinishedTasks == 0;
}

void ThreadPool::join() const
{
	std::unique_lock<Mutex> lock(m_Mutex);
	m_AllDone.wait(lock, [this]() { return m_UnfinishedTasks == 0; });
}
