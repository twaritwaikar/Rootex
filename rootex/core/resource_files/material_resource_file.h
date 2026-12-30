#pragma once

#include "core/renderer/shader.h"
#include "resource_file.h"
#include "image_resource_file.h"
#include "renderer/shaders/register_locations_pixel_shader.h"
#include "renderer/shaders/register_locations_vertex_shader.h"

/// Representation of a material file. Every material type is inherited from this class.
class MaterialResourceFile : public ResourceFile
{
	bool m_IsAlpha = false;

protected:
	MaterialResourceFile(const Type& type, const FilePath& path);

public:
	bool saveMaterialData(const JSON::json& j);

	virtual const Shader* getShader() const = 0;
	virtual Vector<Ref<GPUTexture>> getTextures() const = 0;

	virtual void bindShader() = 0;
	virtual void bindTextures() = 0;
	virtual void bindSamplers() = 0;
	virtual void bindVSCB() = 0;
	virtual void bindPSCB() = 0;

	virtual JSON::json getJSON() const;
	virtual ID3D11ShaderResourceView* getPreview() const = 0;

	void readJSON(const JSON::json& j);

	void setAlpha(bool enabled) { m_IsAlpha = enabled; }
	bool isAlpha() const { return m_IsAlpha; }

	void draw() override;
	template <class T>
	T* as() { return dynamic_cast<T*>(this); }
};

/// Kept separate from the main data buffer class because it needs proper packing
struct PerModelPSCBData
{
	Color color;
	int isLit = 0;
	/// Describes brightness of specular spot, high for metallic material
	float specularIntensity = 2.0f;
	/// Describes angular fall-off of specular spot, high for metallic material
	float specularPower = 30.0f;
	float reflectivity = 0.0f;
	float refractionConstant = 0.5f;
	float refractivity = 0.0f;
	int affectedBySky = 0;
	int hasNormalMap = 0;
	float fresnelPower = 0.0f;
	float fresnelBrightness = 0.0f;
	/// Repeats of the textures per metre, mapped from world space. 0 uses the mesh's own UVs
	float worldTiling = 0.0f;
	/// Puddle reflections, masked by the alpha of the specular map
	float wetness = 0.0f;
	/// Rim light for characters, alpha is its strength
	Color rimColor = Color(0.0f, 0.0f, 0.0f, 0.0f);
	/// With alpha above 0, animated materials are drawn as inked card, shaded towards this colour
	Color inkShadow = Color(0.0f, 0.0f, 0.0f, 0.0f);
};

struct PerFrameCustomPSCBData
{
	float timeMs;
	float deltaTimeMs;
	Vector2 resolution;
	Vector2 mouse;
	float pad[2];
};

struct PerModelVSCBData
{
	Matrix model;
	Matrix modelInverseTranspose;
	PerModelVSCBData() = default;
	PerModelVSCBData(const Matrix& modelMatrix)
	{
		model = modelMatrix.Transpose();
		modelInverseTranspose = modelMatrix.Invert();
	}
};

struct PerModelAnimationVSCBData
{
	Matrix m_BoneTransforms[MAX_BONES];
	PerModelAnimationVSCBData() = default;
	PerModelAnimationVSCBData(const Vector<Matrix>& transforms)
	{
		int N = std::min(MAX_BONES, (int)transforms.size());
		for (int i = 0; i < N; i++)
		{
			m_BoneTransforms[i] = transforms[i].Transpose();
		}
	}
};

struct PerModelDecalPSCBData
{
	Color color;
};

struct BasicMaterialData
{
	String diffuseImage;
	String normalImage;
	String specularImage;
	String lightmapImage;
	PerModelPSCBData pixelBufferData;
};

void to_json(JSON::json& j, const BasicMaterialData& b);
void from_json(const JSON::json& j, BasicMaterialData& b);

struct SkyMaterialData
{
	String skyImage;
	/// Optional pixel shader which draws the sky in place of the cube map (which is still used for reflections)
	String shader;
};

void to_json(JSON::json& j, const SkyMaterialData& s);
void from_json(const JSON::json& j, SkyMaterialData& s);

enum class TYPES_OF_BUFFERS
{
	FLOATCB,
	FLOAT3CB,
	COLORCB
};

struct CustomMaterialData
{
	String vertexShaderPath;
	String pixelShaderPath;
	Vector<Ref<ImageResourceFile>> vertexShaderTextures;
	Vector<Ref<ImageResourceFile>> pixelShaderTextures;
	Vector<float> customConstantBuffers;
	Vector<TYPES_OF_BUFFERS> typeOfCustomConstantBuffers;
};

void to_json(JSON::json& j, const CustomMaterialData& s);
void from_json(const JSON::json& j, CustomMaterialData& s);

struct DecalMaterialData
{
	String decalImage;
	PerModelDecalPSCBData pixelBufferData;
};

void to_json(JSON::json& j, const DecalMaterialData& d);
void from_json(const JSON::json& j, DecalMaterialData& d);
