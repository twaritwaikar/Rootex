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
	HashMap<String, SkeletalAnimation> m_Animations;
	/// Clips loaded from other files, by path. Null if loading failed.
	HashMap<String, Ref<SkeletalAnimation>> m_ExternalClips;

	void appendPose(Vector<BonePose>& pose, const SkeletonNode& node, const SkeletalAnimation& clip, float time) const;
	void computeModelTransforms(Vector<Matrix>& transforms, const SkeletonNode& node, const Vector<BonePose>& pose, size_t& nodeIndex, const Matrix& parentModelTransform, RootExclusion rootExclusion, bool isRootFound, Matrix& rootInverseTransform) const;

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
	void getFinalTransforms(Vector<Matrix>& transforms, const Vector<BonePose>& pose, RootExclusion rootExclusion) const;
};
