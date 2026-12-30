#pragma once

#include "common/common.h"
#include "component.h"

#include "btBulletDynamicsCommon.h"

/// Something soft hanging from a bone of the parent entity's AnimatedModelComponent: a belt strap, a
/// wristband tail. A string of Bullet rigid bodies joined end to end, tied to a kinematic body which follows
/// the bone. It rests against capsules around the body and against the static colliders of the scene. It
/// lives in a physics world of its own, so the player, triggers and raycasts never touch it. The entity's
/// child scenes are its segments, stretched and oriented along it, so give each one a ModelComponent with a
/// unit cube.
class PhysicsChainComponent : public Component
{
	COMPONENT(PhysicsChainComponent, Category::Model);

public:
	/// A capsule between two bones which the chain can't enter
	struct Collider
	{
		String from;
		String to;
		float radius;
	};

private:
	struct Simulation;

	String m_BoneName;
	/// From the bone, in the model's space at the bone's rotation in the rest frame
	Vector3 m_Anchor;
	/// In the bone's frame: which way its flat side spans
	Vector3 m_Side;
	Vector<Collider> m_Colliders;
	float m_SegmentLength;
	float m_Width;
	float m_TipWidth;
	float m_Thickness;
	float m_Gravity;
	/// Share of its speed lost in a second
	float m_Damping;
	/// Share of its anchor's movement which the chain is carried along with: 0 swings freely behind, 1 has no inertia
	float m_Follow;
	bool m_IsShown;

	/// Built from the pose on the first update, and dropped to start again
	Ref<Simulation> m_Simulation;

public:
	PhysicsChainComponent(Entity& owner, const JSON::json& data);
	~PhysicsChainComponent() = default;

	void update(float deltaSeconds);
	/// Lets the chain hang straight down again from the next frame
	void reset() { m_Simulation.reset(); }
	/// Velocity change of the free end, in metres per second
	void impulse(const Vector3& velocity);
	void setShown(bool shown) { m_IsShown = shown; }
	/// World positions of the tied and free ends, as drawn
	Vector3 getRoot() const;
	Vector3 getTip() const;

	JSON::json getJSON() const override;
	void draw() override;
};

DECLARE_COMPONENT(PhysicsChainComponent);
