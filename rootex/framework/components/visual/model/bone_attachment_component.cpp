#include "bone_attachment_component.h"

#include "animated_model_component.h"
#include "model_component.h"
#include "framework/entity.h"
#include "framework/scene.h"
#include "components/space/transform_component.h"

DEFINE_COMPONENT(BoneAttachmentComponent);

AnimatedModelComponent* BoneFrame::ParentModel(Entity& entity)
{
	Scene* parent = entity.getScene() ? entity.getScene()->getParent() : nullptr;
	return parent ? parent->getEntity().getComponent<AnimatedModelComponent>() : nullptr;
}

bool BoneFrame::Find(AnimatedModelComponent& model, const String& bone, Matrix& frame)
{
	Matrix transform;
	if (!model.getBoneTransform(bone, transform))
	{
		return false;
	}
	Vector3 scaling;
	Vector3 translation;
	Quaternion rotation;
	(transform * model.getTransformComponent()->getAbsoluteTransform()).Decompose(scaling, rotation, translation);
	frame = Matrix::CreateFromQuaternion(rotation) * Matrix::CreateTranslation(translation);
	return true;
}

BoneAttachmentComponent::BoneAttachmentComponent(Entity& owner, const JSON::json& data)
    : Component(owner)
    , m_BoneName(data.value("boneName", "RightHand"))
    , m_AlignFrom(data.value("alignFrom", ""))
    , m_AlignTo(data.value("alignTo", ""))
    , m_ForwardTo(data.value("forwardTo", ""))
    , m_OriginBones(data.value("originBones", Vector<String>()))
    , m_Position(data.value("position", Vector3::Zero))
    , m_Rotation(data.value("rotation", Vector3::Zero))
    , m_Scale(data.value("scale", Vector3(1.0f, 1.0f, 1.0f)))
    , m_IsShown(data.value("isShown", true))
{
}

void BoneAttachmentComponent::setOffset(const Vector3& position, const Vector3& rotationDegrees)
{
	m_Position = position;
	m_Rotation = rotationDegrees;
}

bool BoneAttachmentComponent::findFrame(AnimatedModelComponent& model, Matrix& frame) const
{
	if (!BoneFrame::Find(model, m_BoneName, frame))
	{
		return false;
	}

	Matrix from, to;
	if (!model.getBoneTransform(m_AlignFrom, from) || !model.getBoneTransform(m_AlignTo, to))
	{
		return true;
	}

	const Matrix toWorld = model.getTransformComponent()->getAbsoluteTransform();
	auto position = [&](const Matrix& bone) { return Vector3::Transform(bone.Translation(), toWorld); };

	Vector3 origin = frame.Translation();
	Vector3 sum;
	int count = 0;
	for (auto& name : m_OriginBones)
	{
		Matrix bone;
		if (model.getBoneTransform(name, bone))
		{
			sum += position(bone);
			count++;
		}
	}
	if (count)
	{
		origin = sum / (float)count;
	}

	Vector3 y = position(to) - position(from);
	Vector3 z = frame.Backward();
	Matrix forward;
	if (model.getBoneTransform(m_ForwardTo, forward))
	{
		z = position(forward) - frame.Translation();
	}
	y.Normalize();
	z -= y * y.Dot(z);
	if (z.LengthSquared() < 1e-8f)
	{
		return true;
	}
	z.Normalize();
	const Vector3 x = y.Cross(z);

	frame = Matrix(
	    x.x, x.y, x.z, 0.0f,
	    y.x, y.y, y.z, 0.0f,
	    z.x, z.y, z.z, 0.0f,
	    origin.x, origin.y, origin.z, 1.0f);
	return true;
}

void BoneAttachmentComponent::update()
{
	AnimatedModelComponent* model = BoneFrame::ParentModel(getOwner());
	TransformComponent* transform = getOwner().getComponent<TransformComponent>();
	if (!model || !transform)
	{
		return;
	}

	Matrix frame;
	const bool found = findFrame(*model, frame);
	if (ModelComponent* mesh = getOwner().getComponent<ModelComponent>())
	{
		mesh->setVisible(found && m_IsShown && model->isVisible());
	}
	if (!found)
	{
		return;
	}

	const float toRadians = DirectX::XM_PI / 180.0f;
	transform->setAbsoluteTransform(
	    Matrix::CreateScale(m_Scale)
	    * Matrix::CreateFromYawPitchRoll(m_Rotation.y * toRadians, m_Rotation.x * toRadians, m_Rotation.z * toRadians)
	    * Matrix::CreateTranslation(m_Position)
	    * frame);
}

JSON::json BoneAttachmentComponent::getJSON() const
{
	JSON::json j;
	j["boneName"] = m_BoneName;
	j["alignFrom"] = m_AlignFrom;
	j["alignTo"] = m_AlignTo;
	j["forwardTo"] = m_ForwardTo;
	j["originBones"] = m_OriginBones;
	j["position"] = m_Position;
	j["rotation"] = m_Rotation;
	j["scale"] = m_Scale;
	j["isShown"] = m_IsShown;
	return j;
}

void BoneAttachmentComponent::draw()
{
	ImGui::InputText("Bone", &m_BoneName);
	ImGui::DragFloat3("Position", &m_Position.x, 0.005f);
	ImGui::DragFloat3("Rotation", &m_Rotation.x, 1.0f);
	ImGui::DragFloat3("Scale", &m_Scale.x, 0.01f);
	ImGui::Checkbox("Shown", &m_IsShown);
}
