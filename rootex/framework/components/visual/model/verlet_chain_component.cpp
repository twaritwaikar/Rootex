#include "verlet_chain_component.h"

#include "animated_model_component.h"
#include "bone_attachment_component.h"
#include "model_component.h"
#include "framework/entity.h"
#include "framework/scene.h"
#include "components/space/transform_component.h"

DEFINE_COMPONENT(VerletChainComponent);

static constexpr float STEP = 1.0f / 120.0f;

static Quaternion RotationOfNode(Matrix transform)
{
	Vector3 scaling, translation;
	Quaternion rotation;
	transform.Decompose(scaling, rotation, translation);
	return rotation;
}

VerletChainComponent::VerletChainComponent(Entity& owner, const JSON::json& data)
    : Component(owner)
    , m_BoneName(data.value("boneName", "Hips"))
    , m_Anchor(data.value("anchor", Vector3::Zero))
    , m_RestDirection(data.value("restDirection", Vector3(0.0f, -1.0f, 0.0f)))
    , m_Side(data.value("side", Vector3(1.0f, 0.0f, 0.0f)))
    , m_SegmentLength(data.value("segmentLength", 0.07f))
    , m_Width(data.value("width", 0.05f))
    , m_TipWidth(data.value("tipWidth", data.value("width", 0.05f)))
    , m_Thickness(data.value("thickness", 0.012f))
    , m_Gravity(data.value("gravity", 9.8f))
    , m_Damping(data.value("damping", 0.03f))
    , m_Stiffness(data.value("stiffness", 0.02f))
    , m_Follow(data.value("follow", 0.0f))
    , m_IsShown(data.value("isShown", true))
{
	for (auto& collider : data.value("colliders", JSON::json::array()))
	{
		m_Colliders.push_back({ collider.value("from", ""), collider.value("to", ""), collider.value("radius", 0.1f) });
	}
}

void VerletChainComponent::impulse(const Vector3& velocity)
{
	for (size_t i = 1; i < m_Previous.size(); i++)
	{
		m_Previous[i] -= velocity * STEP * ((float)i / (m_Previous.size() - 1));
	}
}

void VerletChainComponent::update(float deltaSeconds)
{
	AnimatedModelComponent* model = BoneFrame::ParentModel(getOwner());
	Scene* scene = getOwner().getScene();
	if (!model || !scene)
	{
		return;
	}
	auto& segments = scene->getChildren();
	const Matrix modelTransform = model->getTransformComponent()->getAbsoluteTransform();

	Matrix bone;
	const bool found = BoneFrame::Find(*model, m_BoneName, bone);
	const bool visible = found && m_IsShown && model->isVisible();
	for (auto& segment : segments)
	{
		if (ModelComponent* mesh = segment->getEntity().getComponent<ModelComponent>())
		{
			mesh->setVisible(visible);
		}
	}
	if (!visible || segments.empty())
	{
		// Don't swing from wherever it was when it shows again
		m_Points.clear();
		return;
	}

	// How far the bone has turned since the rest pose, so that offsets can be given in the character's axes
	Quaternion bind;
	Matrix boneLocal;
	model->getBoneTransform(m_BoneName, boneLocal);
	model->getAnimatedResourceFile()->getBindRotation(m_BoneName, bind);
	const Matrix turned = Matrix::CreateFromQuaternion(bind).Transpose() * Matrix::CreateFromQuaternion(RotationOfNode(boneLocal)) * Matrix::CreateFromQuaternion(RotationOfNode(modelTransform));
	const Quaternion rotation = Quaternion::CreateFromRotationMatrix(turned);
	const Vector3 anchor = bone.Translation() + Vector3::Transform(m_Anchor, rotation);
	Vector3 rest = Vector3::Transform(m_RestDirection, rotation);
	Vector3 side = Vector3::Transform(m_Side, rotation);
	rest.Normalize();
	side.Normalize();

	// Also after a teleport
	if (m_Points.size() != segments.size() + 1 || Vector3::Distance(anchor, m_LastAnchor) > 1.0f)
	{
		m_Points.clear();
		for (size_t i = 0; i <= segments.size(); i++)
		{
			m_Points.push_back(anchor + Vector3(0.0f, -m_SegmentLength * i, 0.0f));
		}
		m_Previous = m_Points;
		m_LastAnchor = anchor;
		m_Accumulator = 0.0f;
	}

	struct Capsule
	{
		Vector3 a, b;
		float radius;
	};
	Vector<Capsule> capsules;
	for (auto& collider : m_Colliders)
	{
		Matrix from, to;
		if (model->getBoneTransform(collider.from, from) && model->getBoneTransform(collider.to, to))
		{
			capsules.push_back({ (from * modelTransform).Translation(), (to * modelTransform).Translation(), collider.radius });
		}
	}

	m_Accumulator = std::min(m_Accumulator + deltaSeconds, 8 * STEP);
	const int steps = (int)(m_Accumulator / STEP);
	m_Accumulator -= steps * STEP;
	for (int step = 1; step <= steps; step++)
	{
		const Vector3 tied = Vector3::Lerp(m_LastAnchor, anchor, (float)step / steps);
		const Vector3 carried = (tied - m_Points[0]) * m_Follow;
		m_Points[0] = tied;
		for (size_t i = 1; i < m_Points.size(); i++)
		{
			m_Points[i] += carried;
			m_Previous[i] += carried;
			const Vector3 velocity = (m_Points[i] - m_Previous[i]) * (1.0f - m_Damping);
			m_Previous[i] = m_Points[i];
			m_Points[i] += velocity + Vector3(0.0f, -m_Gravity * STEP * STEP, 0.0f);
			// Stiffest where it is tied
			m_Points[i] = Vector3::Lerp(m_Points[i], m_Points[i - 1] + rest * m_SegmentLength, m_Stiffness / i);
		}
		for (int iteration = 0; iteration < 3; iteration++)
		{
			for (size_t i = 1; i < m_Points.size(); i++)
			{
				for (auto& capsule : capsules)
				{
					const Vector3 axis = capsule.b - capsule.a;
					const float length = axis.LengthSquared();
					const float along = length > 0.0f ? std::clamp((m_Points[i] - capsule.a).Dot(axis) / length, 0.0f, 1.0f) : 0.0f;
					const Vector3 closest = capsule.a + axis * along;
					Vector3 out = m_Points[i] - closest;
					const float distance = out.Length();
					// Never wider than where the chain is tied, or a capsule around that would keep flinging it out
					const float tiedAlong = length > 0.0f ? std::clamp((anchor - capsule.a).Dot(axis) / length, 0.0f, 1.0f) : 0.0f;
					const float radius = std::min(capsule.radius, Vector3::Distance(anchor, capsule.a + axis * tiedAlong));
					if (distance < radius && distance > 1e-5f)
					{
						out /= distance;
						m_Points[i] = closest + out * radius;
						// It comes to rest against what it touches instead of bouncing off
						Vector3 motion = m_Points[i] - m_Previous[i];
						motion -= out * motion.Dot(out);
						m_Previous[i] = m_Points[i] - motion;
					}
				}
				Vector3 link = m_Points[i] - m_Points[i - 1];
				link.Normalize();
				m_Points[i] = m_Points[i - 1] + link * m_SegmentLength;
			}
		}
	}
	if (steps)
	{
		m_LastAnchor = anchor;
	}

	m_Root = anchor;
	const Vector3 pin = anchor - m_Points[0];
	for (size_t i = 0; i < segments.size(); i++)
	{
		TransformComponent* transform = segments[i]->getEntity().getComponent<TransformComponent>();
		if (!transform)
		{
			continue;
		}
		Vector3 y = m_Points[i] - m_Points[i + 1];
		const float length = y.Length();
		y.Normalize();
		Vector3 x = side - y * y.Dot(side);
		if (x.LengthSquared() < 1e-6f)
		{
			x = y.Cross(Vector3::UnitZ);
		}
		x.Normalize();
		const Vector3 z = x.Cross(y);
		const Vector3 centre = (m_Points[i] + m_Points[i + 1]) * 0.5f + pin;
		const float width = m_Width + (m_TipWidth - m_Width) * (segments.size() > 1 ? (float)i / (segments.size() - 1) : 0.0f);

		const Vector3 sx = x * width;
		// Slightly long so that a bend doesn't open a gap
		const Vector3 sy = y * (length * 1.15f);
		const Vector3 sz = z * m_Thickness;
		transform->setAbsoluteTransform(Matrix(
		    sx.x, sx.y, sx.z, 0.0f,
		    sy.x, sy.y, sy.z, 0.0f,
		    sz.x, sz.y, sz.z, 0.0f,
		    centre.x, centre.y, centre.z, 1.0f));
	}
}

JSON::json VerletChainComponent::getJSON() const
{
	JSON::json j;
	j["boneName"] = m_BoneName;
	j["anchor"] = m_Anchor;
	j["restDirection"] = m_RestDirection;
	j["side"] = m_Side;
	j["segmentLength"] = m_SegmentLength;
	j["width"] = m_Width;
	j["tipWidth"] = m_TipWidth;
	j["thickness"] = m_Thickness;
	j["gravity"] = m_Gravity;
	j["damping"] = m_Damping;
	j["stiffness"] = m_Stiffness;
	j["follow"] = m_Follow;
	j["isShown"] = m_IsShown;
	j["colliders"] = JSON::json::array();
	for (auto& collider : m_Colliders)
	{
		j["colliders"].push_back({ { "from", collider.from }, { "to", collider.to }, { "radius", collider.radius } });
	}
	return j;
}

void VerletChainComponent::draw()
{
	ImGui::InputText("Bone", &m_BoneName);
	ImGui::DragFloat3("Anchor", &m_Anchor.x, 0.005f);
	ImGui::DragFloat3("Rest Direction", &m_RestDirection.x, 0.01f);
	ImGui::DragFloat("Segment Length", &m_SegmentLength, 0.002f, 0.01f, 1.0f);
	ImGui::DragFloat("Width", &m_Width, 0.002f, 0.005f, 1.0f);
	ImGui::DragFloat("Damping", &m_Damping, 0.002f, 0.0f, 1.0f);
	ImGui::DragFloat("Stiffness", &m_Stiffness, 0.002f, 0.0f, 1.0f);
	ImGui::DragFloat("Follow", &m_Follow, 0.01f, 0.0f, 1.0f);
	ImGui::Checkbox("Shown", &m_IsShown);
}
