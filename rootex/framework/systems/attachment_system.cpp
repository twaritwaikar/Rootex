#include "attachment_system.h"

#include "framework/ecs_factory.h"
#include "framework/scene.h"
#include "components/visual/model/bone_attachment_component.h"
#include "components/visual/model/physics_chain_component.h"

AttachmentSystem* AttachmentSystem::GetSingleton()
{
	static AttachmentSystem singleton;
	return &singleton;
}

AttachmentSystem::AttachmentSystem()
    : System("AttachmentSystem", UpdateOrder::PostUpdate, true)
{
}

void AttachmentSystem::update(float deltaMilliseconds)
{
	for (auto& attachment : ECSFactory::GetAllBoneAttachmentComponent())
	{
		attachment.update();
	}
	for (auto& chain : ECSFactory::GetAllPhysicsChainComponent())
	{
		const bool paused = chain.getOwner().getScene()->getIsScenePaused() && m_IsSystemPaused;
		chain.update(paused ? 0.0f : deltaMilliseconds * MS_TO_S);
	}
}
