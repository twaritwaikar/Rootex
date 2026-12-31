#include "custom_render_interface.h"

#include "core/resource_loader.h"
#include "core/resource_files/image_resource_file.h"
#include "renderer/rendering_device.h"
#include "renderer/shaders/register_locations_vertex_shader.h"
#include "renderer/shaders/register_locations_pixel_shader.h"

#include <chrono>

unsigned int CustomRenderInterface::s_TextureCount = 1; // 0 is reserved for white texture

struct PerUIVSCB
{
	Matrix Model;
	PerUIVSCB() = default;
	PerUIVSCB(const Matrix& model)
	{
		Model = model.Transpose();
	}
};

struct PerUIFirePSCB
{
	float time;
	float flames;
	float top;
	float bottom;
};

void CustomRenderInterface::render(GeometryData* geometry, const Rml::Vector2f& translation)
{
	geometry->vertexBuffer.bind();
	geometry->indexBuffer.bind();
	const bool flames = m_FlameTexture && geometry->textureHandle == m_FlameTexture;
	if (flames || geometry->burning)
	{
		static const auto s_Start = std::chrono::steady_clock::now();
		const float time = std::chrono::duration<float>(std::chrono::steady_clock::now() - s_Start).count();
		m_FireShader->bind();
		RenderingDevice::GetSingleton()->editBuffer(PerUIFirePSCB { time, flames ? 1.0f : 0.0f, geometry->top, geometry->bottom }, m_FireBuffer.Get());
		RenderingDevice::GetSingleton()->setPSCB(CUSTOM_PER_OBJECT_PS_CPP, 1, m_FireBuffer.GetAddressOf());
	}
	else
	{
		m_Shader->bind();
	}

	RenderingDevice::GetSingleton()->editBuffer(PerUIVSCB(Matrix::CreateTranslation(translation.x, translation.y, 0.0f) * m_UITransform * Matrix::CreateOrthographic(m_Width, m_Height, 0.0f, 10000.0f)), m_ModelMatrixBuffer.Get());
	RenderingDevice::GetSingleton()->setVSCB(PER_OBJECT_VS_CPP, 1, m_ModelMatrixBuffer.GetAddressOf());

	ID3D11ShaderResourceView* textures[] = { m_Textures[geometry->textureHandle]->getTextureResourceView() };
	RenderingDevice::GetSingleton()->setPSSRV(DIFFUSE_PS_CPP, 1, textures);
	RenderingDevice::GetSingleton()->drawIndexed(geometry->indexBuffer.getCount());
}

Variant CustomRenderInterface::windowResized(const Event* event)
{
	const Vector2& newSize = Extract<Vector2>(event->getData());
	m_Width = newSize.x / m_Scale;
	m_Height = newSize.y / m_Scale;
	return true;
}

CustomRenderInterface::CustomRenderInterface(int width, int height, float scale)
    : m_Width(width)
    , m_Height(height)
    , m_Scale(scale)
{
	m_Binder.bind(RootexEvents::WindowResized, this, &CustomRenderInterface::windowResized);

	BufferFormat format;
	format.push(VertexBufferElement::Type::FloatFloat, "POSITION", D3D11_INPUT_PER_VERTEX_DATA, 0, false, 0);
	format.push(VertexBufferElement::Type::ByteByteByteByte, "COLOR", D3D11_INPUT_PER_VERTEX_DATA, 0, false, 0);
	format.push(VertexBufferElement::Type::FloatFloat, "TEXCOORD", D3D11_INPUT_PER_VERTEX_DATA, 0, false, 0);
	m_Shader.reset(new Shader("rootex/core/renderer/shaders/ui_vertex_shader.hlsl", "rootex/core/renderer/shaders/ui_pixel_shader.hlsl", format));

	m_FireShader.reset(new Shader("rootex/core/renderer/shaders/ui_fire_vertex_shader.hlsl", "rootex/core/renderer/shaders/ui_fire_pixel_shader.hlsl", format));
	m_FireBuffer = RenderingDevice::GetSingleton()->createBuffer<PerUIFirePSCB>(PerUIFirePSCB(), D3D11_BIND_CONSTANT_BUFFER, D3D11_USAGE_DYNAMIC, D3D11_CPU_ACCESS_WRITE);

	m_Textures[0] = ResourceLoader::CreateImageResourceFile("rootex/assets/white.png")->getGPUTexture();

	m_ModelMatrixBuffer = RenderingDevice::GetSingleton()->createBuffer<PerUIVSCB>(PerUIVSCB(), D3D11_BIND_CONSTANT_BUFFER, D3D11_USAGE_DYNAMIC, D3D11_CPU_ACCESS_WRITE);
}

void CustomRenderInterface::RenderGeometry(Rml::Vertex* vertices, int numVertices, int* indices, int numIndices, Rml::TextureHandle texture, const Rml::Vector2f& translation)
{
	GeometryData geometry((UIVertexData*)vertices, numVertices, (int*)indices, numIndices, texture);
	render(&geometry, translation);
}

Rml::CompiledGeometryHandle CustomRenderInterface::CompileGeometry(Rml::Vertex* vertices, int numVertices, int* indices, int numIndices, Rml::TextureHandle texture)
{
	return (Rml::CompiledGeometryHandle) new GeometryData((UIVertexData*)vertices, numVertices, (int*)indices, numIndices, texture);
}

void CustomRenderInterface::RenderCompiledGeometry(Rml::CompiledGeometryHandle geometry, const Rml::Vector2f& translation)
{
	render((GeometryData*)geometry, translation);
}

void CustomRenderInterface::ReleaseCompiledGeometry(Rml::CompiledGeometryHandle geometry)
{
	delete (GeometryData*)geometry;
}

bool CustomRenderInterface::LoadTexture(Rml::TextureHandle& textureHandle, Rml::Vector2i& textureDimensions, const String& source)
{
	Ref<ImageResourceFile> image = ResourceLoader::CreateImageResourceFile(source);

	if (image)
	{
		textureHandle = s_TextureCount;
		m_Textures[textureHandle] = image->getGPUTexture();
		textureDimensions.x = image->getWidth();
		textureDimensions.y = image->getHeight();
		if (source.find("rtx_fire.png") != String::npos)
		{
			m_FlameTexture = textureHandle;
		}
		s_TextureCount++;

		return true;
	}
	return false;
}

bool CustomRenderInterface::GenerateTexture(Rml::TextureHandle& textureHandle, const byte* source, const Rml::Vector2i& sourceDimensions)
{
	textureHandle = s_TextureCount;
	m_Textures[textureHandle].reset(new GPUTexture((const char*)source, sourceDimensions.x, sourceDimensions.y));
	s_TextureCount++;
	return m_Textures[textureHandle] != nullptr;
}

void CustomRenderInterface::ReleaseTexture(Rml::TextureHandle texture)
{
	m_Textures[texture].reset();
}

void CustomRenderInterface::EnableScissorRegion(bool enable)
{
	if (enable)
	{
		RenderingDevice::GetSingleton()->setTemporaryUIScissoredRS();
	}
	else
	{
		RenderingDevice::GetSingleton()->setTemporaryUIRS();
	}
}

void CustomRenderInterface::SetScissorRegion(int x, int y, int width, int height)
{
	RenderingDevice::GetSingleton()->setScissorRectangle((int)(x * m_Scale), (int)(y * m_Scale), (int)(width * m_Scale), (int)(height * m_Scale));
}

void CustomRenderInterface::SetTransform(const Rml::Matrix4f* transform)
{
	if (!transform)
	{
		m_UITransform = Matrix::Identity;
		return;
	}
	m_UITransform = Matrix(transform->data());
}

CustomRenderInterface::GeometryData::GeometryData(const UIVertexData* vertices, size_t verticesSize, int* indices, size_t indicesSize, Rml::TextureHandle texture)
    : vertexBuffer((const char*)vertices, verticesSize, sizeof(UIVertexData), D3D11_USAGE_IMMUTABLE, 0)
    , indexBuffer(indices, indicesSize)
    , textureHandle(texture)
    , top(0.0f)
    , bottom(0.0f)
    , burning(false)
{
	const Rml::Vertex* list = reinterpret_cast<const Rml::Vertex*>(vertices);
	if (verticesSize == 0)
	{
		return;
	}
	burning = list[0].colour.alpha == FIRE_ALPHA || list[0].colour.alpha == MOSAIC_ALPHA;
	top = bottom = list[0].position.y;
	for (size_t i = 1; i < verticesSize; i++)
	{
		top = std::min(top, list[i].position.y);
		bottom = std::max(bottom, list[i].position.y);
	}
}
