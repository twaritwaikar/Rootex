#pragma once

#include "system.h"

/// Places whatever hangs on animated skeletons, after scripts have moved the characters.
class AttachmentSystem : public System
{
	AttachmentSystem();
	AttachmentSystem(AttachmentSystem&) = delete;

public:
	static AttachmentSystem* GetSingleton();

	void update(float deltaMilliseconds) override;
};
