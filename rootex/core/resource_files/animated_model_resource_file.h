#pragma once

#include "resource_file.h"
#include "renderer/mesh.h"
#include "core/animation/animation.h"
#include "animated_basic_material_resource_file.h"

#include "assimp/scene.h"

#include "ozz/animation/offline/raw_animation.h"
#include "ozz/animation/runtime/skeleton.h"

enum class RootExclusion : int
{
	None = 0,
	Translation = 1,
	All = 2
};

/// Representation of an animated 3D model file. Supports .dae files
class AnimatedModelResourceFile : public ResourceFile
{
private:
	explicit AnimatedModelResourceFile(const FilePath& resData);

	Vector<Pair<Ref<AnimatedBasicMaterialResourceFile>, Vector<Mesh>>> m_Meshes;

	HashMap<String, unsigned int> m_BoneMapping;
	Vector<Matrix> m_BoneOffsets;

	Ptr<SkeletonNode> m_RootNode;
	/// The nodes as ozz's skeleton, in the order of appendJoint()
	ozz::unique_ptr<ozz::animation::Skeleton> m_Skeleton;
	/// Bone skinned to each node, or -1
	Vector<int> m_NodeBones;
	/// Model space position of each node in the rest pose
	Vector<Vector3> m_RestPositions;
	/// Node name to its place in a pose
	HashMap<String, size_t> m_NodeIndices;
	Vector<int> m_ParentIndices;
	/// Nodes named like an earlier one, each with the index of that first one
	Vector<Pair<int, int>> m_DuplicateNodes;
	/// Model space rotation of each node in the pose the mesh was skinned in
	HashMap<String, Quaternion> m_BindRotations;
	size_t m_NodeCount = 0;

	void indexNodes(const SkeletonNode& node, int parent);
	HashMap<String, Ref<AnimationClip>> m_Animations;
	/// Clips loaded from other files, by path. Null if loading failed.
	HashMap<String, Ref<AnimationClip>> m_ExternalClips;

	/// Keys by node name
	typedef HashMap<String, ozz::animation::offline::RawAnimation::JointTrack> ClipKeys;

	void buildSkeleton();
	/// Makes the ozz animation of a clip. Nodes without keys keep their bind pose. Returns null on failure.
	Ref<AnimationClip> buildClip(float duration, const ClipKeys& keys) const;

	friend class ResourceLoader;

public:
	static Matrix AiMatrixToMatrix(const aiMatrix4x4& aiMatrix);

	explicit AnimatedModelResourceFile(AnimatedModelResourceFile&) = delete;
	explicit AnimatedModelResourceFile(AnimatedModelResourceFile&&) = delete;
	~AnimatedModelResourceFile() = default;

	void reimport() override;

	Vector<Pair<Ref<AnimatedBasicMaterialResourceFile>, Vector<Mesh>>>& getMeshes() { return m_Meshes; }
	HashMap<String, Ref<AnimationClip>>& getAnimations() { return m_Animations; }
	size_t getBoneCount() const { return m_BoneOffsets.size(); }

	void setNodeHierarchy(aiNode* currentAiNode, Ptr<SkeletonNode>& currentNode);

	Vector<String> getAnimationNames();

	/// Loads the animation in `path`, which must use the same skeleton as this model. Returns null on failure.
	const AnimationClip* getClip(const String& path);

	/// Null if the model failed to load
	const ozz::animation::Skeleton* getSkeleton() const { return m_Skeleton.get(); }
	Vector3 getRestPosition(int node) const { return m_RestPositions[node]; }
	/// Bone matrices for the model space transforms of the skeleton's nodes.
	/// `nodeTransforms` receives the model space transform of every node of the hierarchy.
	void getFinalTransforms(Vector<Matrix>& transforms, const Vector<ozz::math::Float4x4>& models, RootExclusion rootExclusion, Vector<Matrix>* nodeTransforms = nullptr) const;
	/// Shrinks to `point` everything skinned to a bone which isn't `root` or one of its descendants
	void collapseOutside(Vector<Matrix>& transforms, int root, const Vector3& point) const;
	/// Index into `nodeTransforms`, or -1 if there is no such node
	int getNodeIndex(const String& name) const;
	/// Some files repeat the skeleton, e.g. once per mesh, and skin to any of the copies. This gives every node the pose of the first of its name, which is the one getNodeIndex() finds.
	void copyPoseToDuplicates(Vector<ozz::math::SoaTransform>& pose) const;
	bool getBindRotation(const String& name, Quaternion& rotation) const;
	/// -1 for the root
	int getParentIndex(int node) const { return m_ParentIndices[node]; }
};
