#include "physics_chain_component.h"

#include "animated_model_component.h"
#include "bone_attachment_component.h"
#include "model_component.h"
#include "core/physics/bullet_conversions.h"
#include "framework/entity.h"
#include "framework/scene.h"
#include "components/physics/collision_component.h"
#include "components/space/transform_component.h"
#include "systems/physics_system.h"

DEFINE_COMPONENT(PhysicsChainComponent);

static constexpr float STEP = 1.0f / 240.0f;
/// A longer frame runs the chain slow instead of far
static constexpr int MAX_STEPS = 8;
static constexpr float LINK_RADIUS = 0.01f;
static constexpr float LINK_MASS = 0.02f;
/// Metres the anchor may move in a frame before it counts as a teleport
static constexpr float TELEPORT = 0.5f;

/// Only links and what they can rest against collide
static constexpr int LINK_GROUP = 1;
static constexpr int SOLID_GROUP = 2;

static Quaternion RotationOfNode(Matrix transform)
{
	Vector3 scaling, translation;
	Quaternion rotation;
	transform.Decompose(scaling, rotation, translation);
	return rotation;
}

static float DistanceToSegment(const Vector3& point, const Vector3& a, const Vector3& b)
{
	const Vector3 axis = b - a;
	const float length = axis.LengthSquared();
	const float along = length > 0.0f ? std::clamp((point - a).Dot(axis) / length, 0.0f, 1.0f) : 0.0f;
	return Vector3::Distance(point, a + axis * along);
}

static btTransform CapsuleBetween(const Vector3& a, const Vector3& b)
{
	Vector3 axis = b - a;
	axis.Normalize();
	return btTransform(shortestArcQuat(btVector3(0.0f, 1.0f, 0.0f), VecTobtVector3(axis)), VecTobtVector3((a + b) * 0.5f));
}

/// Bullet sets pools aside for 4096 contacts a world, several megabytes, where a strap has a handful.
/// It allocates one by one past the pool's size
static btDefaultCollisionConstructionInfo SmallPools()
{
	btDefaultCollisionConstructionInfo info;
	info.m_defaultMaxPersistentManifoldPoolSize = 64;
	info.m_defaultMaxCollisionAlgorithmPoolSize = 64;
	return info;
}

struct PhysicsChainComponent::Simulation
{
	struct Body
	{
		Ptr<btCollisionShape> shape;
		Ptr<btRigidBody> body;
	};
	struct Capsule
	{
		Body body;
		Collider bones;
		Vector3 a, b;
		Vector3 lastA, lastB;
		float radius;
	};

	btDefaultCollisionConfiguration configuration { SmallPools() };
	btCollisionDispatcher dispatcher { &configuration };
	btDbvtBroadphase broadphase;
	btSequentialImpulseConstraintSolver solver;
	btDiscreteDynamicsWorld world { &dispatcher, &broadphase, &solver, &configuration };

	Body root;
	Vector<Body> links;
	Vector<Ptr<btTypedConstraint>> joints;
	Vector<Capsule> capsules;
	/// Copies of the scene's static colliders which are within reach
	HashMap<const btCollisionObject*, Ptr<btCollisionObject>> surroundings;

	Vector3 lastAnchor;
	Vector3 anchor;
	float accumulator = 0.0f;

	static Body MakeBody(btCollisionShape* shape, float mass, const btTransform& transform)
	{
		btVector3 inertia(0.0f, 0.0f, 0.0f);
		if (mass > 0.0f)
		{
			shape->calculateLocalInertia(mass, inertia);
		}
		Body made;
		made.shape.reset(shape);
		made.body = std::make_unique<btRigidBody>(btRigidBody::btRigidBodyConstructionInfo(mass, nullptr, shape, inertia));
		made.body->setWorldTransform(transform);
		made.body->setInterpolationWorldTransform(transform);
		made.body->setActivationState(DISABLE_DEACTIVATION);
		if (mass == 0.0f)
		{
			made.body->setCollisionFlags(made.body->getCollisionFlags() | btCollisionObject::CF_KINEMATIC_OBJECT);
		}
		return made;
	}

	static void Place(btRigidBody& body, const btTransform& transform)
	{
		body.setWorldTransform(transform);
		body.setInterpolationWorldTransform(transform);
	}

	/// Where link i ends, the end further from the anchor
	Vector3 end(size_t i, float length) const
	{
		return BtVector3ToVec(links[i].body->getWorldTransform() * btVector3(0.0f, -length * 0.5f, 0.0f));
	}

	~Simulation()
	{
		for (auto& joint : joints)
		{
			world.removeConstraint(joint.get());
		}
		for (auto& link : links)
		{
			world.removeRigidBody(link.body.get());
		}
		for (auto& capsule : capsules)
		{
			world.removeRigidBody(capsule.body.body.get());
		}
		for (auto& [original, copy] : surroundings)
		{
			world.removeCollisionObject(copy.get());
		}
		world.removeRigidBody(root.body.get());
	}

	void build(const Vector3& at, int count, float length, float gravity, float damping)
	{
		anchor = lastAnchor = at;
		world.setGravity(btVector3(0.0f, -gravity, 0.0f));
		world.getSolverInfo().m_numIterations = 20;

		root = MakeBody(new btSphereShape(LINK_RADIUS), 0.0f, btTransform(btQuaternion::getIdentity(), VecTobtVector3(at)));
		world.addRigidBody(root.body.get(), 0, 0);

		btRigidBody* above = root.body.get();
		btVector3 pivot(0.0f, 0.0f, 0.0f);
		for (int i = 0; i < count; i++)
		{
			const Vector3 centre = at - Vector3(0.0f, length * (i + 0.5f), 0.0f);
			Body link = MakeBody(new btCapsuleShape(LINK_RADIUS, length), LINK_MASS, btTransform(btQuaternion::getIdentity(), VecTobtVector3(centre)));
			// A thin capsule's own inertia is too small for the solver: the links would spin up and throw the chain about
			const float inertia = LINK_MASS * length * length;
			link.body->setMassProps(LINK_MASS, btVector3(inertia, inertia, inertia));
			link.body->updateInertiaTensor();
			link.body->setDamping(damping, damping);
			link.body->setFriction(0.8f);
			world.addRigidBody(link.body.get(), LINK_GROUP, SOLID_GROUP);

			joints.push_back(std::make_unique<btPoint2PointConstraint>(*above, *link.body, pivot, btVector3(0.0f, length * 0.5f, 0.0f)));
			world.addConstraint(joints.back().get(), true);

			above = link.body.get();
			pivot = btVector3(0.0f, -length * 0.5f, 0.0f);
			links.push_back(std::move(link));
		}
	}

	/// Never wider than where the chain is tied, or a capsule around that would keep pushing it away
	void fit(Capsule& capsule) const
	{
		const float radius = std::max(std::min(capsule.bones.radius, DistanceToSegment(anchor, capsule.a, capsule.b)) - LINK_RADIUS, 0.005f);
		if (std::abs(radius - capsule.radius) > 0.002f)
		{
			Ptr<btCollisionShape> shape = std::make_unique<btCapsuleShape>(radius, Vector3::Distance(capsule.a, capsule.b));
			capsule.body.body->setCollisionShape(shape.get());
			capsule.body.shape = std::move(shape);
			capsule.radius = radius;
		}
	}

	/// Keeps the copies in step with the static colliders within `reach` of the anchor
	/// Kinematic ones are left out: they follow characters, and the player's own would push the chain off them
	void findSurroundings(float reach)
	{
		const btVector3 low = VecTobtVector3(anchor - Vector3(reach, reach, reach));
		const btVector3 high = VecTobtVector3(anchor + Vector3(reach, reach, reach));
		HashMap<const btCollisionObject*, Ptr<btCollisionObject>> found;
		const btCollisionObjectArray& objects = PhysicsSystem::GetSingleton()->getCollisionObjects();
		for (int i = 0; i < objects.size(); i++)
		{
			const btCollisionObject* object = objects[i];
			const btBroadphaseProxy* proxy = object->getBroadphaseHandle();
			if (!object->isStaticObject() || object->isKinematicObject() || !object->hasContactResponse() || !proxy
			    || !(proxy->m_collisionFilterGroup & (int)CollisionMask::Architecture)
			    || !TestAabbAgainstAabb2(low, high, proxy->m_aabbMin, proxy->m_aabbMax))
			{
				continue;
			}
			auto known = surroundings.find(object);
			if (known != surroundings.end() && known->second->getCollisionShape() == object->getCollisionShape())
			{
				found[object] = std::move(known->second);
				surroundings.erase(known);
			}
			else
			{
				Ptr<btCollisionObject> copy = std::make_unique<btCollisionObject>();
				copy->setCollisionShape(const_cast<btCollisionShape*>(object->getCollisionShape()));
				world.addCollisionObject(copy.get(), SOLID_GROUP, LINK_GROUP);
				found[object] = std::move(copy);
			}
			found[object]->setWorldTransform(object->getWorldTransform());
		}
		for (auto& [original, copy] : surroundings)
		{
			world.removeCollisionObject(copy.get());
		}
		surroundings = std::move(found);
	}

	void advance(float deltaSeconds, float follow)
	{
		accumulator = std::min(accumulator + deltaSeconds, MAX_STEPS * STEP);
		const int steps = (int)(accumulator / STEP);
		accumulator -= steps * STEP;
		for (int step = 1; step <= steps; step++)
		{
			const float along = (float)step / steps;
			const btVector3 tied = VecTobtVector3(Vector3::Lerp(lastAnchor, anchor, along));
			const btVector3 carried = (tied - root.body->getWorldTransform().getOrigin()) * follow;
			Place(*root.body, btTransform(btQuaternion::getIdentity(), tied));
			for (auto& link : links)
			{
				btTransform moved = link.body->getWorldTransform();
				moved.getOrigin() += carried;
				Place(*link.body, moved);
			}
			for (auto& capsule : capsules)
			{
				Place(*capsule.body.body, CapsuleBetween(Vector3::Lerp(capsule.lastA, capsule.a, along), Vector3::Lerp(capsule.lastB, capsule.b, along)));
			}
			world.stepSimulation(STEP, 0);
		}
		if (steps)
		{
			lastAnchor = anchor;
			for (auto& capsule : capsules)
			{
				capsule.lastA = capsule.a;
				capsule.lastB = capsule.b;
			}
		}
	}
};

PhysicsChainComponent::PhysicsChainComponent(Entity& owner, const JSON::json& data)
    : Component(owner)
    , m_BoneName(data.value("boneName", "Hips"))
    , m_Anchor(data.value("anchor", Vector3::Zero))
    , m_Side(data.value("side", Vector3(1.0f, 0.0f, 0.0f)))
    , m_SegmentLength(data.value("segmentLength", 0.07f))
    , m_Width(data.value("width", 0.05f))
    , m_TipWidth(data.value("tipWidth", data.value("width", 0.05f)))
    , m_Thickness(data.value("thickness", 0.012f))
    , m_Gravity(data.value("gravity", 9.8f))
    , m_Damping(data.value("damping", 0.99f))
    , m_Follow(data.value("follow", 0.9f))
    , m_IsShown(data.value("isShown", true))
{
	for (auto& collider : data.value("colliders", JSON::json::array()))
	{
		m_Colliders.push_back({ collider.value("from", ""), collider.value("to", ""), collider.value("radius", 0.1f) });
	}
}

void PhysicsChainComponent::impulse(const Vector3& velocity)
{
	if (!m_Simulation)
	{
		return;
	}
	auto& links = m_Simulation->links;
	for (size_t i = 0; i < links.size(); i++)
	{
		links[i].body->setLinearVelocity(links[i].body->getLinearVelocity() + VecTobtVector3(velocity * ((float)(i + 1) / links.size())));
	}
}

Vector3 PhysicsChainComponent::getRoot() const
{
	return m_Simulation ? m_Simulation->anchor : Vector3::Zero;
}

Vector3 PhysicsChainComponent::getTip() const
{
	if (!m_Simulation || m_Simulation->links.empty())
	{
		return Vector3::Zero;
	}
	// The bodies may be a step behind the pose
	return m_Simulation->end(m_Simulation->links.size() - 1, m_SegmentLength) + m_Simulation->anchor - m_Simulation->lastAnchor;
}

void PhysicsChainComponent::update(float deltaSeconds)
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
		m_Simulation.reset();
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
	Vector3 side = Vector3::Transform(m_Side, rotation);
	side.Normalize();

	const auto boneEnds = [&](const Collider& collider, Vector3& a, Vector3& b) {
		Matrix from, to;
		if (!model->getBoneTransform(collider.from, from) || !model->getBoneTransform(collider.to, to))
		{
			return false;
		}
		a = (from * modelTransform).Translation();
		b = (to * modelTransform).Translation();
		return true;
	};

	// Start again after a teleport, or if the chain has been torn far from where it is tied
	if (m_Simulation
	    && (m_Simulation->links.size() != segments.size()
	        || Vector3::Distance(anchor, m_Simulation->anchor) > TELEPORT
	        || !(Vector3::Distance(m_Simulation->end(segments.size() - 1, m_SegmentLength), m_Simulation->lastAnchor) < 2.0f * m_SegmentLength * segments.size())))
	{
		m_Simulation.reset();
	}
	if (!m_Simulation)
	{
		m_Simulation = std::make_shared<Simulation>();
		m_Simulation->build(anchor, (int)segments.size(), m_SegmentLength, m_Gravity, m_Damping);
		for (auto& collider : m_Colliders)
		{
			Vector3 a, b;
			if (!boneEnds(collider, a, b))
			{
				continue;
			}
			Simulation::Capsule capsule = { Simulation::MakeBody(new btCapsuleShape(collider.radius, Vector3::Distance(a, b)), 0.0f, CapsuleBetween(a, b)), collider, a, b, a, b, collider.radius };
			m_Simulation->fit(capsule);
			m_Simulation->world.addRigidBody(capsule.body.body.get(), SOLID_GROUP, LINK_GROUP);
			m_Simulation->capsules.push_back(std::move(capsule));
		}
	}

	Simulation& simulation = *m_Simulation;
	simulation.anchor = anchor;
	for (auto& capsule : simulation.capsules)
	{
		boneEnds(capsule.bones, capsule.a, capsule.b);
		simulation.fit(capsule);
	}
	simulation.findSurroundings(m_SegmentLength * segments.size() + 0.1f);
	simulation.advance(deltaSeconds, m_Follow);

	const Vector3 pin = anchor - simulation.lastAnchor;
	Vector3 upper = anchor;
	for (size_t i = 0; i < segments.size(); i++)
	{
		const Vector3 lower = simulation.end(i, m_SegmentLength) + pin;
		Vector3 y = upper - lower;
		const Vector3 centre = (upper + lower) * 0.5f;
		upper = lower;

		TransformComponent* transform = segments[i]->getEntity().getComponent<TransformComponent>();
		if (!transform)
		{
			continue;
		}
		const float length = y.Length();
		y.Normalize();
		Vector3 x = side - y * y.Dot(side);
		if (x.LengthSquared() < 1e-6f)
		{
			x = y.Cross(Vector3::UnitZ);
		}
		x.Normalize();
		const Vector3 z = x.Cross(y);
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

JSON::json PhysicsChainComponent::getJSON() const
{
	JSON::json j;
	j["boneName"] = m_BoneName;
	j["anchor"] = m_Anchor;
	j["side"] = m_Side;
	j["segmentLength"] = m_SegmentLength;
	j["width"] = m_Width;
	j["tipWidth"] = m_TipWidth;
	j["thickness"] = m_Thickness;
	j["gravity"] = m_Gravity;
	j["damping"] = m_Damping;
	j["follow"] = m_Follow;
	j["isShown"] = m_IsShown;
	j["colliders"] = JSON::json::array();
	for (auto& collider : m_Colliders)
	{
		j["colliders"].push_back({ { "from", collider.from }, { "to", collider.to }, { "radius", collider.radius } });
	}
	return j;
}

void PhysicsChainComponent::draw()
{
	bool changed = ImGui::InputText("Bone", &m_BoneName);
	changed |= ImGui::DragFloat3("Anchor", &m_Anchor.x, 0.005f);
	changed |= ImGui::DragFloat("Segment Length", &m_SegmentLength, 0.002f, 0.01f, 1.0f);
	ImGui::DragFloat("Width", &m_Width, 0.002f, 0.005f, 1.0f);
	changed |= ImGui::DragFloat("Gravity", &m_Gravity, 0.1f, 0.0f, 30.0f);
	changed |= ImGui::DragFloat("Damping", &m_Damping, 0.002f, 0.0f, 1.0f);
	ImGui::DragFloat("Follow", &m_Follow, 0.01f, 0.0f, 1.0f);
	ImGui::Checkbox("Shown", &m_IsShown);
	if (changed)
	{
		reset();
	}
}
