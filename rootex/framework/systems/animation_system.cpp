#include "animation_system.h"

#include "framework/ecs_factory.h"
#include "components/visual/model/animated_model_component.h"
#include "scene_loader.h"
#include "systems/transform_system.h"

AnimationSystem* AnimationSystem::GetSingleton()
{
	static AnimationSystem singleton;
	return &singleton;
}

AnimationSystem::AnimationSystem()
    : System("AnimationSystem", UpdateOrder::Animation, true)
{
}

void AnimationSystem::update(float deltaMilliseconds)
{
	// Scripts have just moved things, and children only hear of it here or when rendering. Planted feet
	// need where the model is this frame, or they trail it by as far as it moves in one
	TransformSystem::GetSingleton()->calculateTransforms(SceneLoader::GetSingleton()->getRootScene());

	for (auto& amc : ECSFactory::GetAllAnimatedModelComponent())
	{
		if (!(amc.getOwner().getScene()->getIsScenePaused() && m_IsSystemPaused))
		{
			if (amc.isPlaying() && (!amc.hasEnded() || amc.isTransitioning() || amc.isProcedural()))
			{
				amc.update(deltaMilliseconds);
			}
		}
	}
}
