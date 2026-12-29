#pragma once

#include "common/common.h"
#include "component.h"

class AnimatedModelComponent;

/// The frame of a skeleton bone, without its scale
struct BoneFrame
{
	/// World space frame of `bone`, in metres whatever units the rig uses. False if there is no such bone.
	static bool Find(AnimatedModelComponent& model, const String& bone, Matrix& frame);
	/// The animated model which the entity's parent scene wears, or null
	static AnimatedModelComponent* ParentModel(Entity& entity);
};

/// Makes its entity follow a bone of the parent entity's AnimatedModelComponent: weapons, lanterns, hats.
///
/// The frame is the bone's own, unless "alignFrom" and "alignTo" are set. Then +Y points from the first to
/// the second, +Z towards "forwardTo" and the origin is the average of "originBones", which works whatever
/// axes a rig gives its bones. "position", "rotation" (degrees) and "scale" offset the entity in that frame.
class BoneAttachmentComponent : public Component
{
	COMPONENT(BoneAttachmentComponent, Category::Model);

	String m_BoneName;
	String m_AlignFrom;
	String m_AlignTo;
	String m_ForwardTo;
	Vector<String> m_OriginBones;
	Vector3 m_Position;
	Vector3 m_Rotation;
	Vector3 m_Scale;
	bool m_IsShown;

	bool findFrame(AnimatedModelComponent& model, Matrix& frame) const;

public:
	BoneAttachmentComponent(Entity& owner, const JSON::json& data);
	~BoneAttachmentComponent() = default;

	void update();

	void setBone(const String& bone) { m_BoneName = bone; }
	void setOffset(const Vector3& position, const Vector3& rotationDegrees);
	void setShown(bool shown) { m_IsShown = shown; }
	bool isShown() const { return m_IsShown; }

	JSON::json getJSON() const override;
	void draw() override;
};

DECLARE_COMPONENT(BoneAttachmentComponent);
