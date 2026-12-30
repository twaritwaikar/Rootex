#pragma once

#include "resource_file.h"
#include "renderer/mesh.h"
#include "core/animation/animation.h"
#include "animated_basic_material_resource_file.h"

#include "assimp/scene.h"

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
	/// Node name to its place in a pose
	HashMap<String, size_t> m_NodeIndices;
	Vector<int> m_ParentIndices;
	/// Nodes named like an earlier one, each with the index of that first one
	Vector<Pair<int, int>> m_DuplicateNodes;
	/// Model space rotation of each node in the pose the mesh was skinned in
	HashMap<String, Quaternion> m_BindRotations;
	size_t m_NodeCount = 0;

	void indexNodes(const SkeletonNode& node, int parent);
	HashMap<String, SkeletalAnimation> m_Animations;
	/// Clips loaded from other files, by path. Null if loading failed.
	HashMap<String, Ref<SkeletalAnimation>> m_ExternalClips;

	void appendPose(Vector<BonePose>& pose, const SkeletonNode& node, const SkeletalAnimation& clip, float time) const;
	void computeModelTransforms(Vector<Matrix>& transforms, const SkeletonNode& node, const Vector<BonePose>& pose, size_t& nodeIndex, const Matrix& parentModelTransform, RootExclusion rootExclusion, bool isRootFound, Matrix& rootInverseTransform, Vector<Matrix>* nodeTransforms) const;

	friend class ResourceLoader;

public:
	static Matrix AiMatrixToMatrix(const aiMatrix4x4& aiMatrix);

	explicit AnimatedModelResourceFile(AnimatedModelResourceFile&) = delete;
	explicit AnimatedModelResourceFile(AnimatedModelResourceFile&&) = delete;
	~AnimatedModelResourceFile() = default;

	void reimport() override;

	Vector<Pair<Ref<AnimatedBasicMaterialResourceFile>, Vector<Mesh>>>& getMeshes() { return m_Meshes; }
	HashMap<String, SkeletalAnimation>& getAnimations() { return m_Animations; }
	size_t getBoneCount() const { return m_BoneOffsets.size(); }

	void setNodeHierarchy(aiNode* currentAiNode, Ptr<SkeletonNode>& currentNode);

	Vector<String> getAnimationNames();
	float getAnimationStartTime(const String& animationName) const;
	float getAnimationEndTime(const String& animationName) const;

	/// Loads the animation in `path`, which must use the same skeleton as this model. Returns null on failure.
	const SkeletalAnimation* getClip(const String& path);

	/// Local transforms of every node of the hierarchy at `time`.
	void getPose(Vector<BonePose>& pose, const SkeletalAnimation& clip, float time) const;
	/// Bone matrices for a pose obtained from getPose().
	/// `nodeTransforms` receives the model space transform of every node of the hierarchy.
	void getFinalTransforms(Vector<Matrix>& transforms, const Vector<BonePose>& pose, RootExclusion rootExclusion, Vector<Matrix>* nodeTransforms = nullptr) const;
	/// Index into `nodeTransforms`, or -1 if there is no such node
	int getNodeIndex(const String& name) const;
	/// Some files repeat the skeleton, e.g. once per mesh, and skin to any of the copies. This gives every node the pose of the first of its name, which is the one getNodeIndex() finds.
	void copyPoseToDuplicates(Vector<BonePose>& pose) const;
	bool getBindRotation(const String& name, Quaternion& rotation) const;
	/// -1 for the root
	int getParentIndex(int node) const { return m_ParentIndices[node]; }
};
