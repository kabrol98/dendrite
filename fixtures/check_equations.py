"""Check the equations, and the problems the app makes from them.

python3 fixtures/check_equations.py                      the file alone
python3 fixtures/check_equations.py --generated FILE     also every problem in FILE, at least 1,000 for each unknown
python3 fixtures/check_equations.py --self-test

Make FILE with the app's own code (about 30 MB):
    DENDRITE_EXPORT=FILE Packages/DendriteCore/test.sh --filter exportsProblemsForTheCheck

LAWS is a second copy of the physics, written from the meaning of each law and not from the app's formulas. A law only says
when a set of numbers fits. The answer comes from searching for the number that makes it fit, in SI units, so a slip in a
rearrangement, a conversion or a constant in the app shows up here. Units are checked by carrying their dimensions through
the same laws.
"""
import argparse
import json
import math
import re
import sys
from collections import Counter, defaultdict
from fractions import Fraction
from pathlib import Path

from strict_json import load, parse

ROOT = Path(__file__).resolve().parent.parent
CASES = 1000

# MARK: Units

# Size in SI, then powers of meter, kilogram, second, ampere, kelvin and mole.
BASE = {
    "m": (1, (1, 0, 0, 0, 0, 0)), "g": (1e-3, (0, 1, 0, 0, 0, 0)), "s": (1, (0, 0, 1, 0, 0, 0)), "A": (1, (0, 0, 0, 1, 0, 0)),
    "K": (1, (0, 0, 0, 0, 1, 0)), "mol": (1, (0, 0, 0, 0, 0, 1)), "N": (1, (1, 1, -2, 0, 0, 0)), "J": (1, (2, 1, -2, 0, 0, 0)),
    "W": (1, (2, 1, -3, 0, 0, 0)), "Pa": (1, (-1, 1, -2, 0, 0, 0)), "C": (1, (0, 0, 1, 1, 0, 0)), "V": (1, (2, 1, -3, -1, 0, 0)),
    "Ω": (1, (2, 1, -3, -2, 0, 0)), "F": (1, (-2, -1, 4, 2, 0, 0)), "T": (1, (0, 1, -2, -1, 0, 0)), "Hz": (1, (0, 0, -1, 0, 0, 0)),
    "D": (1, (-1, 0, 0, 0, 0, 0)), "L": (1e-3, (3, 0, 0, 0, 0, 0)), "M": (1e3, (-3, 0, 0, 0, 0, 1)), "atm": (101325, (-1, 1, -2, 0, 0, 0)),
    "mmHg": (133.322, (-1, 1, -2, 0, 0, 0)), "min": (60, (0, 0, 1, 0, 0, 0)), "days": (86400, (0, 0, 1, 0, 0, 0)),
    # Only ever a difference here, so it is the same size as a kelvin.
    "°C": (1, (0, 0, 0, 0, 1, 0)), "dB": (1, (0,) * 6),
}
PREFIX = {"k": 1e3, "c": 1e-2, "m": 1e-3, "μ": 1e-6, "n": 1e-9, "p": 1e-12}
RAISED = str.maketrans("⁰¹²³⁴⁵⁶⁷⁸⁹⁻", "0123456789-")


class Quantity:
    """A number with dimensions. Adding or comparing two of different kinds fails, as does a log of one that has any."""

    def __init__(self, value, powers=(0,) * 6):
        self.value, self.powers = value, tuple(map(Fraction, powers))

    @staticmethod
    def of(x):
        return x if isinstance(x, Quantity) else Quantity(x)

    def same(self, other, sign):
        other = Quantity.of(other)
        if self.powers != other.powers:
            raise ValueError("adds or compares different kinds of quantity")
        return Quantity(self.value + sign * other.value, self.powers)

    __add__ = __radd__ = lambda self, other: self.same(other, 1)
    __sub__ = lambda self, other: self.same(other, -1)
    __rsub__ = lambda self, other: Quantity.of(other).same(self, -1)
    __neg__ = lambda self: Quantity(-self.value, self.powers)

    def __mul__(self, other):
        other = Quantity.of(other)
        return Quantity(self.value * other.value, [a + b for a, b in zip(self.powers, other.powers)])

    __rmul__ = __mul__

    def __truediv__(self, other):
        return self * Quantity.of(other) ** -1

    def __rtruediv__(self, other):
        return Quantity.of(other) / self

    def __pow__(self, n):
        if isinstance(n, Quantity):
            n = n.plain()
        return Quantity(self.value ** n, [p * Fraction(n).limit_denominator(100) for p in self.powers])

    def __rpow__(self, base):
        return Quantity(base ** self.plain())

    def plain(self):
        if any(self.powers):
            raise ValueError("needs a plain number and has a unit")
        return self.value


def lg(x):
    return Quantity(math.log10(x.plain())) if isinstance(x, Quantity) else math.log10(x)


def unit(text):
    """"J/(mol·K)" as its size in SI and its dimensions."""
    if not text:
        return 1.0, (0,) * 6
    top, _, bottom = text.partition("/")
    size, powers = 1.0, [0] * 6
    for part, sign in [(p, 1) for p in top.split("·")] + [(p, -1) for p in bottom.strip("()").split("·") if p]:
        name = part.translate(RAISED)
        power = re.search(r"-?\d+$", name)
        name, n = (name[:power.start()], int(power[0])) if power else (name, 1)
        if name in BASE:
            scale, base = BASE[name]
        elif name[:1] in PREFIX and name[1:] in BASE:
            scale, base = BASE[name[1:]]
            scale *= PREFIX[name[0]]
        else:
            raise ValueError(f"unknown unit {part!r}")
        size *= scale ** (sign * n)
        powers = [p + sign * n * b for p, b in zip(powers, base)]
    return size, tuple(powers)


# MARK: The laws

MOLAR = unit("M")[0]
TRUE = {  # CODATA, or worked out from it.
    "g": 9.80665, "k": 8.9875518e9, "c0": 2.99792458e8, "R_atm": 8.314462618, "F_c": 96485.332, "I0": 1e-12, "h_p": 6.62607015e-34,
    "v_air": 343.0, "S25": 8.314462618 * 298.15 * math.log(10) / 96485.332, "S37": 8.314462618 * 310.15 * math.log(10) / 96485.332,
    "RT25": 8.314462618 * 298.15 * math.log(10), "ln2": math.log(2),
    "pi8": math.pi / 8, "eps0": 8.8541878e-12, "Kw": 1.008e-14,
}
# Each gives the two sides that have to be equal. `v` has the variables and constants by ID, in SI.
M = lambda v, name: v[name] / v["_M"]  # a concentration over 1 mol/L
LAWS = {
    "velocity_time": lambda v: ((v["v"] - v["v0"]) / v["t"], v["a"]),
    # The average of the first and last speed, times the time.
    "displacement_time": lambda v: (v["dx"] / v["t"], (v["v0"] + (v["v0"] + v["a"] * v["t"])) / 2),
    # That average again, with the time taken to gain the speed.
    "velocity_displacement": lambda v: (v["dx"], (v["v"] + v["v0"]) / 2 * ((v["v"] - v["v0"]) / v["a"])),
    "newton_second_law": lambda v: (v["F"] / v["m"], v["a"]),
    "weight_on_incline": lambda v: (v["F"] / v["s"], v["m"] * v["g"]),
    "kinetic_friction": lambda v: (v["f"] / v["N"], v["mu"]),
    "torque": lambda v: (v["tau"] / v["r"], v["F"] * v["s"]),
    "lever_balance": lambda v: (v["F1"] * v["d1"] - v["F2"] * v["d2"], 0 * v["F1"] * v["d1"]),
    "work": lambda v: (v["W"] / v["d"], v["F"] * v["c"]),
    "work_energy_theorem": lambda v: (v["W"], v["m"] * (v["v"] - v["v0"]) * (v["v"] + v["v0"]) / 2),
    # Momentum times the average speed while it was gained.
    "kinetic_energy": lambda v: (v["KE"], (v["m"] * v["v"]) * (v["v"] / 2)),
    "gravitational_energy": lambda v: (v["PE"] / v["h"], v["m"] * v["g"]),
    # The average force, half of the last one, times the stretch.
    "spring_energy": lambda v: (v["PE"] / v["x"], (v["k"] * v["x"]) / 2),
    "power": lambda v: (v["P"] * v["t"], v["W"]),
    "hookes_law": lambda v: (v["F"] / v["x"], v["k"]),
    "period_frequency": lambda v: (v["f"] * v["T"], 1),
    "wave_speed": lambda v: (v["v"] / v["f"], v["l"]),
    "hydrostatic_pressure": lambda v: ((v["P"] - v["P0"]) / v["h"], v["rho"] * v["g"]),
    "buoyancy": lambda v: (v["F"] / v["g"], v["rho"] * v["Vd"]),
    "continuity": lambda v: (v["A1"] * v["v1"] - v["A2"] * v["v2"], 0 * v["A1"] * v["v1"]),
    # Energy of each cubic meter is the same before and after.
    "bernoulli_level": lambda v: (v["dP"] + v["rho"] * v["v1"] * v["v1"] / 2, v["rho"] * v["v2"] * v["v2"] / 2),
    # The pressure lost is what the speed and the height gained.
    "bernoulli": lambda v: (v["P1"] - v["P2"], v["rho"] * ((v["v2"] - v["v1"]) * (v["v2"] + v["v1"]) / 2 + v["g"] * (v["h2"] - v["h1"]))),
    # Like Ohm's law, with the tube's resistance to flow.
    "poiseuille": lambda v: (v["dP"] / v["Q"], v["L"] * v["eta"] / (v["pi8"] * (v["r"] * v["r"]) * (v["r"] * v["r"]))),
    "pascal": lambda v: (v["F1"] * v["A2"], v["F2"] * v["A1"]),
    "poiseuille_radius": lambda v: (v["Q2"] / v["Q1"], v["x"] * v["x"] * v["x"] * v["x"]),
    "ideal_gas": lambda v: (v["P"] * v["Vg"] / v["T"], v["n"] * v["R_atm"]),
    "combined_gas": lambda v: (v["P1"] * v["V1"] * v["T2"], v["P2"] * v["V2"] * v["T1"]),
    "dalton": lambda v: (v["Pa"] / v["P"], v["X"]),
    "coulomb": lambda v: (v["F"] * v["r"] * v["r"], v["k"] * v["q1"] * v["q2"]),
    "field_force": lambda v: (v["F"] / v["q"], v["E"]),
    "point_charge_field": lambda v: (v["E"] * v["r"] * v["r"], v["k"] * v["q"]),
    "point_charge_potential": lambda v: (v["V"] * v["r"], v["k"] * v["q"]),
    "voltage_work": lambda v: (v["U"] / v["q"], v["dV"]),
    "ohm": lambda v: (v["V"] / v["I"], v["R"]),
    "electric_power": lambda v: (v["P"] / v["V"], v["I"]),
    "power_resistance": lambda v: (v["P"] / v["I"], v["I"] * v["R"]),
    "resistivity": lambda v: (v["R"] * v["A"], v["rho"] * v["L"]),
    "resistors_series": lambda v: (v["Rs"] - v["R1"], v["R2"]),
    # The same voltage across both, so the products match.
    "resistors_parallel": lambda v: (v["Rp"] * (v["R1"] + v["R2"]), v["R1"] * v["R2"]),
    "capacitance": lambda v: (v["Q"] / v["Cap"], v["V"]),
    "parallel_plates": lambda v: (v["Cap"] * v["d"], v["eps0"] * v["A"]),
    # The same voltage: the charges for one volt add up.
    "capacitors_parallel": lambda v: (v["Cp"] - v["C2"], v["C1"]),
    # The same charge: for one unit of it, the voltages add up.
    "capacitors_series": lambda v: (v["Cs"] * (v["C1"] + v["C2"]), v["C1"] * v["C2"]),
    # The charge moved through the average voltage.
    "capacitor_energy": lambda v: (v["U"], (v["Cap"] * v["V"]) * (v["V"] / 2)),
    "magnetic_force": lambda v: (v["F"] / (v["q"] * v["v"]), v["B"] * v["s"]),
    "cell_potential": lambda v: (v["Ec"], v["Ecell"] + v["Ea"]),
    # The charge of n moles of electrons, moved through the voltage, is the work given out.
    "cell_free_energy": lambda v: (v["G"] + v["n"] * v["F_c"] * v["E"], 0 * v["G"]),
    "electrolysis": lambda v: (v["ne"] * v["F_c"], v["I"] * v["t"]),
    "nernst_cell": lambda v: ((v["E0"] - v["E"]) * v["n"] / v["S25"], lg(v["Q"])),
    "membrane_potential": lambda v: (v["E"] * v["z"] / v["S37"], lg(v["co"]) - lg(v["ci"]) if not isinstance(v["co"], Quantity) else lg(v["co"] / v["ci"])),
    "sound_level": lambda v: (v["I"] / v["I0"], 10 ** (v["b"] / 10)),
    # Each wave is shorter by the distance the source moves in one period.
    "doppler_approach": lambda v: (v["v_air"] / v["fo"], v["v_air"] / v["f"] - v["vs"] / v["f"]),
    "photon_energy": lambda v: (v["E"] / v["f"], v["h_p"]),
    "beer_lambert": lambda v: (v["A"] / v["l"], v["e"] * v["c"]),
    "refractive_index": lambda v: (v["n"] * v["v"], v["c0"]),
    "snell": lambda v: (v["n1"] * v["s1"] - v["n2"] * v["s2"], 0 * v["n1"]),
    "thin_lens": lambda v: (v["f"] * (v["do"] + v["di"]), v["do"] * v["di"]),
    "magnification": lambda v: (v["m"] * v["do"] + v["di"], 0 * v["di"]),
    "lens_power": lambda v: (v["P"] * v["f"], 1),
    "radioactive_decay": lambda v: (v["N"] / v["N0"], math.e ** (-math.log(2) * v["t"] / v["T"])),
    "dilution": lambda v: (v["M1"] * v["V1"], v["M2"] * v["V2"]),
    "solubility_product": lambda v: (v["Ksp"], M(v, "s") * M(v, "s")),
    "osmotic_pressure": lambda v: (v["Pi"] / v["T"], v["i"] * v["M"] * v["R_atm"]),
    "ph": lambda v: (M(v, "H"), 10 ** (-v["pH"])),
    "water_ions": lambda v: (M(v, "H") * M(v, "OH"), v["Kw"]),
    "weak_acid": lambda v: (M(v, "H") * M(v, "H"), v["Ka"] * M(v, "C")),
    "henderson_hasselbalch": lambda v: (v["A"] / v["HA"], 10 ** (v["pH"] - v["pKa"])),
    "titration": lambda v: (v["Ma"] * v["Va"], v["Mb"] * v["Vb"]),
    "heat_capacity": lambda v: (v["Q"] / v["dT"], v["m"] * v["c"]),
    "latent_heat": lambda v: (v["Q"] / v["m"], v["L"]),
    "first_law": lambda v: (v["U"] + v["W"], v["Q"]),
    "pv_work": lambda v: (v["W"] / v["dV"], v["P"]),
    "gibbs": lambda v: (v["H"] - v["G"], v["T"] * v["S"]),
    "free_energy_k": lambda v: (-v["G"] / v["RT25"], lg(v["K"])),
    "free_energy_q": lambda v: ((v["G"] - v["G0"]) / v["RT25"], lg(v["Q"])),
    "rate_law": lambda v: (v["r"] / (v["B"] * v["B"]), v["k"] * v["A"]),
    "first_order_half_life": lambda v: (v["th"] * v["k"], v["ln2"]),
    # The share of enzyme that holds substrate.
    "michaelis_menten": lambda v: (v["v"] * (v["Km"] + v["S"]), v["Vmax"] * v["S"]),
    # Everyone who has neither two normal alleles nor two recessive ones.
    "hardy_weinberg": lambda v: (v["c"], v["Npop"] * (1 - v["q2"] - (1 - v["q2"] ** 0.5) ** 2)),
}

# What can occur on the exam or in the world, by unit, or by equation and variable for a plain number.
BOUNDS = {
    "m/s": (0.05, 3e8), "m/s²": (0.1, 50), "s": (0.1, 1e5), "m": (0.01, 1000), "kg": (0.1, 5000), "N": (1e-5, 1e5), "N·m": (0.1, 1000), "J": (-1e6, 1e6), "W": (0.05, 1e4),
    "N/m": (10, 1e4), "cm": (-500, 500), "Hz": (1, 1e17), "ms": (0.5, 1000), "Pa": (100, 1e6), "kg/m³": (500, 2000), "L": (0.05, 100), "cm²": (0.5, 1000),
    "mL/min": (0.1, 1e4), "atm": (0.05, 100), "K": (200, 600), "mol": (1e-3, 10), "mmHg": (1, 3000), "μC": (0.5, 1e4), "N/C": (10, 1e6), "V": (-3, 1e4),
    "A": (0.01, 50), "Ω": (1e-3, 1000), "Ω·m": (1e-9, 1e-5), "m²": (1e-8, 1e-4), "μF": (0.5, 1000), "T": (0.01, 10), "kJ/mol": (-700, 700), "mM": (0.1, 500),
    "mV": (-150, 150), "W/m²": (1e-12, 10), "dB": (0, 140), "M⁻¹·cm⁻¹": (100, 1e5), "μM": (1, 1000), "D": (-25, 25), "mg": (0.1, 1000), "days": (1, 100),
    "M": (1e-13, 20), "mL": (1, 1000), "g": (1, 2000), "J/(g·°C)": (0.1, 4.2), "°C": (1, 100), "kPa": (10, 1000), "J/(mol·K)": (-400, 400), "M/s": (1e-7, 100),
    "M⁻²·s⁻¹": (0.01, 100), "s⁻¹": (1e-4, 10), "μM/s": (0.5, 1000),
    "mL/s": (1e-3, 10), "mm": (0.05, 10), "Pa·s": (5e-4, 0.01), "pF": (1, 1e5), "nC": (0.1, 100), "kJ": (0.1, 5000), "J/g": (100, 3000),
}
PLAIN = {
    "s": (0.05, 1), "c": (0.05, 1), "s1": (0.05, 0.99), "s2": (0.05, 0.99), "mu": (0.01, 1), "X": (0.01, 0.99), "x": (0.25, 4), "n": (1, 4), "n1": (1, 2.5), "n2": (1, 2.5),
    "z": (-2, 3), "Q": (1e-6, 1e6), "K": (1e-10, 1e10), "A": (0.05, 2), "m": (-20, 20), "Ksp": (1e-20, 1e-2), "i": (1, 4), "pH": (0, 14), "pKa": (2, 13), "Ka": (1e-10, 1e-2),
    "q2": (1e-5, 0.5), "Npop": (50, 1e6),
}
PLAIN_IN = {("hardy_weinberg", "c"): (1, 1e5)}
# Whole by nature.
COUNTS = {("cell_free_energy", "n"), ("nernst_cell", "n"), ("membrane_potential", "z"), ("osmotic_pressure", "i"), ("hardy_weinberg", "c"), ("hardy_weinberg", "Npop")}


def short(equation_id):
    return equation_id.removeprefix("eq.")


def digits(value):
    """How many significant digits a number needs, up to 14."""
    return len(f"{abs(value):.13e}".split("e")[0].replace(".", "").rstrip("0"))


def in_si(values, units):
    return {name: value * units[name][0] for name, value in values.items()}


def solve(law, known, unknown, low, high):
    """The value of `unknown` between two others that makes the two sides equal, by halving the gap."""
    def gap(x):
        left, right = law({**known, unknown: x})
        return left - right

    at_low, at_high = gap(low), gap(high)
    if at_low == 0 or at_high == 0:
        return low if at_low == 0 else high
    if (at_low > 0) == (at_high > 0):
        raise ValueError("no answer in the allowed range")
    for _ in range(200):
        middle = (low + high) / 2
        if middle in (low, high):
            break
        at_middle = gap(middle)
        if at_middle == 0:
            return middle
        if (at_middle > 0) == (at_low > 0):
            low = middle
        else:
            high = middle
    return (low + high) / 2


# MARK: The file


def deck_problems(deck, topics):
    out, constants = [], {c["id"]: c for c in deck["constants"]}
    sources = {s["id"] for s in deck["sources"]}
    ids = [e["id"] for e in deck["equations"]]
    out += [f"{i}: listed twice" for i, n in Counter(ids).items() if n > 1]
    out += [f"{i}: no law to check it against" for i in ids if short(i) not in LAWS]
    out += [f"eq.{i}: missing from the file" for i in LAWS if f"eq.{i}" not in ids]
    for c in constants.values():
        try:
            size, _ = unit(c["unit"])
        except ValueError as error:
            out.append(f"constant {c['id']}: {error}")
            continue
        if c["id"] not in TRUE:
            out.append(f"constant {c['id']}: no true value to check it against")
        elif abs(c["value"] * size / TRUE[c["id"]] - 1) > 0.04:
            out.append(f"constant {c['id']}: more than 4% from its true value")
    for s in deck["sources"]:
        if not re.match(r"https://(openstax\.org|en\.wikipedia\.org|www\.ncbi\.nlm\.nih\.gov|(bio|chem)\.libretexts\.org)/", s["url"]):
            out.append(f"source {s['id']}: site not allowed")
    for name in sources - {s for e in deck["equations"] for s in e["sources"]}:
        out.append(f"source {name}: not used")

    for e in deck["equations"]:
        say = lambda text, e=e: out.append(f"{e['id']}: {text}")
        if not re.fullmatch(r"eq\.[a-z0-9_]+", e["id"]):
            say("malformed ID")
        if e["topic"] not in topics:
            say("not on a broad topic")
        if not set(e["sources"]) <= sources or not e["sources"]:
            say("unknown source")
        for field in ("name", "equation", "use", "applies", "mistake", "setup"):
            value = e[field]
            if value != value.strip() or "  " in value or not value:
                say(f"{field} has stray spaces or is empty")
            if "'" in value or '"' in value or "http" in value or "—" in value:
                say(f"{field} has a straight quote, a link or a dash")
            if field not in ("name", "equation") and not value.endswith("."):
                say(f"{field} doesn't end in a period")
        if e["equation"] in e["use"] or "=" in e["use"]:
            say("the recall prompt gives the equation away")
        variables = {v["id"]: v for v in e["variables"]}
        for v in variables.values():
            bare = lambda text: re.sub(r"\W", "", text)
            if short(e["id"]) not in ("hookes_law", "hardy_weinberg", "work_energy_theorem") and bare(v["symbol"]) not in bare(e["equation"]):
                say(f"{v['symbol']} is not in the equation")
            shown = list(v.get("values", []))
            if len(set(shown)) != len(shown) or any(digits(x) > 3 or x == 0 for x in shown):
                say(f"{v['id']} has a repeated, zero or long number")
            if v["unit"] and v["unit"] not in BOUNDS:
                say(f"no bounds for a value in {v['unit']}")
                continue
            for x in shown + [v["min"], v["max"]]:
                if not bound(e, v)[0] <= x <= bound(e, v)[1]:
                    say(f"{v['id']} = {x} is out of bounds")
            try:
                if "factor" in v:
                    (size, kind), (used, same) = unit(v["unit"]), unit(v["base_unit"])
                    if kind != same or not math.isclose(size / used, v["factor"], rel_tol=1e-12):
                        say(f"{v['id']} converts {v['unit']} to {v['base_unit']} wrongly")
            except ValueError as error:
                say(str(error))
        try:
            dimensions(e, constants)
        except (ValueError, KeyError) as error:
            say(f"units don't fit: {error}")
    return out


def bound(equation, variable):
    if variable["unit"]:
        return BOUNDS[variable["unit"]]
    return PLAIN_IN.get((short(equation["id"]), variable["id"])) or PLAIN[variable["id"]]


def dimensions(equation, constants):
    """Carries units through the law. Any size will do, as long as logs and roots exist."""
    v = {"_M": Quantity(MOLAR, unit("M")[1])}
    for item in equation["variables"] + [constants[c] for c in equation["constants"]]:
        size, powers = unit(item["unit"])
        start = item.get("value") or item.get("values", [item.get("max")])[0]
        v[item["id"]] = Quantity(abs(start) * size, powers)
    left, right = LAWS[short(equation["id"])](v)
    left, right = Quantity.of(left), Quantity.of(right)
    # A zero made from a product keeps the units of that product.
    if left.powers != right.powers:
        raise ValueError("the two sides differ")


# MARK: Generated problems


def read_answer(text):
    """"−4.5 × 10⁻³ N" as its number and its unit."""
    match = re.fullmatch(r"(−?)(?:([\d,]+(?:\.\d+)?)(?: × 10([⁻⁰¹²³⁴⁵⁶⁷⁸⁹]+))?|10([⁻⁰¹²³⁴⁵⁶⁷⁸⁹]+))(?: (.+))?", text)
    if not match:
        raise ValueError(f"unreadable answer {text!r}")
    sign, lead, power, alone, name = match.groups()
    value = float((lead or "1").replace(",", "") + "e" + (power or alone or "0").translate(RAISED))
    return -value if sign else value, name or ""


def generated_problems(deck, lines, needed=CASES):
    """Each line: [equation ID, unknown, {variable: shown value}, answer, answer as text, tolerance kind, tolerance]."""
    out, counts, known = [], Counter(), {}
    constants = {c["id"]: c for c in deck["constants"]}
    equations = {e["id"]: e for e in deck["equations"]}
    seen = defaultdict(set)
    for number, line in enumerate(lines, 1):
        case = parse(line)
        if case[0] not in equations:
            out.append(f"line {number}: unknown equation {case[0]}")
            continue
        counts[case[0], case[1]] += 1
        key = line.strip()
        if key in known:
            continue
        known[key] = True
        seen[case[0], case[1]].add(key)
        try:
            out += [f"{case[0]}, {case[1]}: {p} in {json.dumps(case[2])}" for p in case_problems(equations[case[0]], constants, *case[1:])]
        except (ValueError, KeyError, OverflowError) as error:
            out.append(f"{case[0]}, {case[1]}: {error} in {json.dumps(case[2])}")
    for e in deck["equations"]:
        for u in e["unknowns"]:
            n = counts[e["id"], u["id"]]
            if n < needed:
                out.append(f"{e['id']}, {u['id']}: {n} problems, needs {needed}")
    return out, sum(counts.values()), {k: len(v) for k, v in seen.items()}


def case_problems(equation, constants, unknown, givens, answer, text, kind, tolerance):
    variables = {v["id"]: v for v in equation["variables"]}
    if set(givens) != set(variables) - {unknown} or unknown not in {u["id"] for u in equation["unknowns"]}:
        return ["shows the wrong quantities"]
    out, law = [], LAWS[short(equation["id"])]
    for name, value in {**givens, unknown: answer}.items():
        v, (low, high) = variables[name], bound(equation, variables[name])
        if not low * (0.97 if low > 0 else 1.03) <= value <= high * (1.03 if high > 0 else 0.97):
            out.append(f"{name} = {value} is out of bounds")
        if name != unknown and digits(value) > 3:
            out.append(f"{name} = {value} is too long")
        if (short(equation["id"]), name) in COUNTS and abs(value - round(value)) > 1e-6:
            out.append(f"{name} = {value} is not whole")
    units = {name: unit(v["unit"]) for name, v in variables.items()}
    size = units[unknown][0]
    low, high = variables[unknown]["min"], variables[unknown]["max"]
    room = 0.03 * max(abs(low), abs(high)) if low < 0 else 0
    low, high = (low - room, high + room) if low < 0 else (low * 0.9, high * 1.1)

    def work_out(table):
        fixed = {c: table[c] for c in equation["constants"]}
        return solve(law, {"_M": MOLAR, **fixed, **in_si(givens, units)}, unknown, low * size, high * size) / size

    found = work_out({c: constants[c]["value"] * unit(constants[c]["unit"])[0] for c in equation["constants"]})
    if not math.isclose(found, answer, rel_tol=1e-7):
        out.append(f"answer {answer}, but {found} fits")
    shown, name = read_answer(text)
    if name != variables[unknown]["unit"]:
        out.append(f"answer in {name!r}")
    if not math.isclose(shown, found, rel_tol=0.01):
        out.append(f"shows {text!r}, but {found} fits")
    if kind not in ("relative", "absolute") or not 0 < tolerance <= (0.1 if kind == "relative" else 4):
        out.append("odd tolerance")
    allowed = tolerance * abs(answer) if kind == "relative" else tolerance
    # She may know the constants better than the problem gives them. The speed of sound has no one value.
    exact = {c: constants[c]["value"] if c == "v_air" else TRUE[c] for c in equation["constants"]}
    if abs(work_out(exact) - answer) > allowed:
        out.append("marks the answer from exact constants wrong")
    return out


# MARK: Running


def load_deck():
    topics = {t["id"] for t in load(ROOT / "curriculum/syllabus.json")["topics"] if t["parent"] == t["category"]}
    return load(ROOT / "curriculum/equations.json"), topics


def self_test():
    deck, topics = load_deck()
    assert deck_problems(deck, topics) == [], deck_problems(deck, topics)
    assert unit("J/(g·°C)") == (1000.0, (2, 0, -2, 0, -1, 0)) and unit("M⁻²·s⁻¹")[1] == (6, 0, -1, 0, 0, -2) and digits(0.00250) == 2
    assert read_answer("−4.5 × 10⁻³ N") == (-0.0045, "N") and read_answer("10⁵") == (1e5, "") and read_answer("12,000 m/s") == (12000, "m/s")

    def broken(expected, change):
        copy = json.loads(json.dumps(deck))
        change(copy, {e["id"]: e for e in copy["equations"]})
        found = deck_problems(copy, topics)
        assert any(expected in p for p in found), (expected, found)

    variable = lambda e, name: next(v for v in e["variables"] if v["id"] == name)
    broken("listed twice", lambda d, e: d["equations"].append(e["eq.ohm"]))
    broken("missing from the file", lambda d, e: d["equations"].remove(e["eq.ohm"]))
    broken("no law", lambda d, e: e["eq.ohm"].update(id="eq.other"))
    broken("units don't fit", lambda d, e: variable(e["eq.ohm"], "I").update(unit="V"))
    broken("units don't fit", lambda d, e: variable(e["eq.gibbs"], "S").update(unit="kJ/mol"))
    broken("wrongly", lambda d, e: variable(e["eq.buoyancy"], "Vd").update(factor=0.01))
    broken("out of bounds", lambda d, e: variable(e["eq.ideal_gas"], "T")["values"].append(20))
    broken("long number", lambda d, e: variable(e["eq.ohm"], "R")["values"].append(3.141))
    broken("true value", lambda d, e: d["constants"][0].update(value=11))
    broken("broad topic", lambda d, e: e["eq.ohm"].update(topic="ohms_law"))
    broken("gives the equation away", lambda d, e: e["eq.ohm"].update(use="It is V = IR."))
    broken("not in the equation", lambda d, e: variable(e["eq.ohm"], "I").update(symbol="J"))
    broken("unknown source", lambda d, e: e["eq.ohm"].update(sources=["nowhere"]))
    broken("straight quote", lambda d, e: e["eq.ohm"].update(mistake="It's wrong."))

    def problems(*case, needed=0):
        return generated_problems(deck, [json.dumps(c) for c in case], needed)[0]

    good = [
        ["eq.ohm", "R", {"V": 12, "I": 3}, 4, "4 Ω", "relative", 0.05],
        ["eq.coulomb", "F", {"q1": 2, "q2": 5, "r": 0.3}, 1, "1 N", "relative", 0.05],
        ["eq.ph", "pH", {"H": 2e-5}, 5 - math.log10(2), "4.7", "absolute", 0.1],
        ["eq.thin_lens", "di", {"f": 20, "do": 10}, -20, "−20 cm", "relative", 0.05],
        ["eq.cell_free_energy", "G", {"n": 2, "E": 1.1}, -220, "−220 kJ/mol", "relative", 0.05],
        ["eq.radioactive_decay", "t", {"N0": 80, "N": 10, "T": 5}, 15, "15 days", "relative", 0.05],
    ]
    assert problems(*good) == [], problems(*good)

    def wrong(expected, index, place, value):
        case = json.loads(json.dumps(good[index]))
        case[place] = value
        found = problems(case)
        assert any(expected in p for p in found), (expected, found)

    wrong("fits", 0, 3, 4.01)
    wrong("fits", 1, 3, 0.3)  # the distance not squared
    wrong("fits", 1, 3, 1e-6)  # one charge not converted
    wrong("no answer", 0, 2, {"V": 1e6, "I": 3})
    wrong("fits", 3, 3, 20)
    wrong("shows", 0, 4, "4.2 Ω")
    wrong("answer in", 0, 4, "4 V")
    wrong("unreadable", 0, 4, "four")
    wrong("wrong quantities", 0, 2, {"V": 12})
    wrong("too long", 0, 2, {"V": 12.34, "I": 3})
    wrong("odd tolerance", 0, 6, 0.5)
    wrong("exact constants", 4, 6, 0.01)
    wrong("unknown equation", 0, 0, "eq.nothing")
    assert any("needs 2" in p for p in problems(*good, needed=2))
    print("Self-test passed: every broken equation and wrong answer was caught")


def main():
    parser = argparse.ArgumentParser(description="Check the equations and the problems made from them.")
    parser.add_argument("--generated", type=Path)
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        return self_test()
    deck, topics = load_deck()
    out = deck_problems(deck, topics)
    unknowns = sum(len(e["unknowns"]) for e in deck["equations"])
    print(f"{len(deck['equations'])} equations, {unknowns} unknowns, {len({e['topic'] for e in deck['equations']})} topics")
    if args.generated and not out:
        with args.generated.open(encoding="utf-8") as lines:
            out, total, distinct = generated_problems(deck, lines)
        few = sorted(distinct.items(), key=lambda item: item[1])[:5]
        print(f"{total} problems, {sum(distinct.values())} different. Fewest: " + ", ".join(f"{e} {u} {n}" for (e, u), n in few))
    if out:
        sys.exit("\n".join(out[:60] + [f"{len(out)} problems found"]))
    print("Equation check passed")


if __name__ == "__main__":
    main()
