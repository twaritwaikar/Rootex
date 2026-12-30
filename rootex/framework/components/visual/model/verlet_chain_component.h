#pragma once

#include "common/common.h"
#include "component.h"

/// Something soft hanging from a bone of the parent entity's AnimatedModelComponent: a belt strap, a
/// wristband tail. A verlet chain simulated in world space; the entity's child scenes are its segments,
/// stretched and oriented along it, so give each one a ModelComponent with a unit cube.
class VerletChainComponent : public Component
{
	COMPONENT(VerletChainComponent, Category::Model);

public:
	/// A capsule between two bones which the chain can't enter
	struct Collider
	{
		String from;
		String to;
		float radius;
	};

private:
	String m_BoneName;
	/// From the bone, in the model's space at the bone's rotation in the rest frame
	Vector3 m_Anchor;
	/// In the bone's frame: where it hangs out towards, and which way its flat side spans
	Vector3 m_RestDirection;
	Vector3 m_Side;
	Vector<Collider> m_Colliders;
	float m_SegmentLength;
	float m_Width;
	float m_TipWidth;
	float m_Thickness;
	float m_Gravity;
	float m_Damping;
	float m_Stiffness;
	/// Share of its anchor's movement which the chain is carried along with: 0 swings freely behind, 1 has no inertia
	float m_Follow;
	bool m_IsShown;

	Vector<Vector3> m_Points;
	Vector<Vector3> m_Previous;
	Vector3 m_LastAnchor;
	/// Where it was tied at the last update. The points may be a step behind.
	Vector3 m_Root;
	float m_Accumulator = 0.0f;

public:
	VerletChainComponent(Entity& owner, const JSON::json& data);
	~VerletChainComponent() = default;

	void update(float deltaSeconds);
	/// Lets the chain hang straight down again from the next frame
	void reset() { m_Points.clear(); }
	/// Velocity change of the free end, in metres per second
	void impulse(const Vector3& velocity);
	void setShown(bool shown) { m_IsShown = shown; }
	/// World positions of the tied and free ends, as drawn
	Vector3 getRoot() const { return m_Root; }
	Vector3 getTip() const { return m_Points.empty() ? Vector3::Zero : m_Points.back() + m_Root - m_Points.front(); }

	JSON::json getJSON() const override;
	void draw() override;
};

DECLARE_COMPONENT(VerletChainComponent);
