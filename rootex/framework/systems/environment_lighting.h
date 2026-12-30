#pragma once

#include "common/common.h"
#include "core/renderer/constant_buffer.h"

/// Ambient light of the surroundings, from probes baked per scene. Each probe holds the light arriving at its
/// point as nine spherical harmonic coefficients, saved beside the scene as <name>.probes.json. Every object
/// gets a blend of the probes near it, which replaces most of the directional light's flat ambient colour.
class EnvironmentLighting
{
public:
	static constexpr int COEFFICIENTS = 9;

	struct Probe
	{
		Vector3 position;
		/// Weights of 1, y, z, x, xy, yz, 3z^2 - 1, xz, x^2 - y^2 of a surface's normal
		Vector3 sh[COEFFICIENTS];
	};

private:
	Vector<Probe> m_Probes;
	/// Brings the captured light up to the level of the flat ambient colour it stands in for
	float m_Gain = 1.0f;
	float m_Strength = 1.0f;
	bool m_IsEnabled = true;
	bool m_IsBakeRequested = false;
	bool m_IsBaking = false;

	EnvironmentLighting() = default;

	void computeGain();
	String getProbeFile() const;

public:
	static EnvironmentLighting* GetSingleton();

	/// Reads the probes of the current scene, if it has been baked
	void load();
	/// Takes freshly baked probes into use and writes them beside the scene
	void setProbes(const Vector<Probe>& probes);
	/// Fills the environment terms of an object's constant buffer, blended for where it stands
	void fill(const Vector3& position, PerModelPSCB& buffer) const;

	/// Bakes at the start of the next rendered frame
	void requestBake() { m_IsBakeRequested = true; }
	bool takeBakeRequest();
	/// Objects drawn into a probe don't light themselves from probes
	void setBaking(bool baking) { m_IsBaking = baking; }

	void setEnabled(bool enabled) { m_IsEnabled = enabled; }
	bool isEnabled() const { return m_IsEnabled; }
	void setStrength(float strength) { m_Strength = strength; }
	float getStrength() const { return m_Strength; }
	int getProbeCount() const { return m_Probes.size(); }
};
