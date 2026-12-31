```@meta
CurrentModule = WowFilter
```

# The wow model

## An off-centre record

Suppose that the platter turns at a constant angular rate ``W`` about the spindle, ``O``, and that the centre of the
groove spiral, ``C``, is a distance ``e`` from it. The groove under the stylus has radius ``r`` about ``C``.

![An off-centre record. The platter turns about O, but the groove is a circle about C, a distance e away, so the distance from O to the stylus changes as the record turns.](../images/geometry.svg)

As the record turns through an angle ``Wu``, the distance from the spindle to the stylus is

```math
\label{eq:rho}\tag{1}
\rho(u) = e\cos(Wu + \varphi) + \sqrt{r^2 - e^2\sin^2(Wu + \varphi)}
        = r + e\cos(Wu + \varphi) + O\!\left(\frac{e^2}{r}\right),
```

where ``\varphi`` depends on where the record started. The groove passes the stylus at a speed proportional
to ``\rho``. Relative to its average, the speed is therefore

```math
\label{eq:speed0}\tag{2}
v(u) = \frac{\rho(u)}{r} = 1 + d\cos(Wu + \varphi), \qquad d = \frac{e}{r}.
```

The neglected term is of order ``d^2``: about ``10^{-4}`` for a depth ``d`` of 1%. An offset of 1 mm gives 0.7% at the
outer edge of an LP (``r \approx 146`` mm) and 1.7% near the label (``r \approx 60`` mm).

A tone recorded at frequency ``f`` is heard at ``f\,v(u)``. The peak swing in pitch is

```math
\label{eq:cents}\tag{3}
1200\log_2(1 + d) \approx 1731\,d \ \text{cents}.
```

## Depth and phase that change

Through a side ``r`` shrinks, so the depth grows. Other small effects, such as the movement of the pickup
arm, can shift the phase. The model lets both change smoothly:

```math
\label{eq:speed}\tag{4}
v(u) = 1 + \operatorname{Re}\!\left[z(u)\,e^{iWu}\right], \qquad
z(u) = \sum_{k=0}^{K} c_k\, s^k, \qquad s = \frac{u - T/2}{T/2},
```

with complex coefficients ``c_k``. The depth at time ``u`` is ``\lvert z(u)\rvert`` and the phase is ``\arg z(u)``. The order
``K`` is chosen from the data, from 0 (constant) to 5. Scaling time to ``-1 \le s \le 1`` keeps the regression well
conditioned.

The complex form has a practical advantage: ``v`` is linear in the real and imaginary parts of every
``c_k``, so the fit needs no search over phase.

## The time map

A sound at time ``u`` in the recording belongs at the true time

```math
\label{eq:tau0}\tag{5}
\tau(u) = \int_0^u v(u')\,\mathrm{d}u'.
```

The integral has a closed form. Look for a polynomial ``g(u) = \sum_k g_k s^k`` with

```math
\frac{\mathrm{d}}{\mathrm{d}u}\left[g(u)\,e^{iWu}\right] = z(u)\,e^{iWu}
\quad\Longrightarrow\quad g'(u) + iW\,g(u) = z(u).
```

As ``\mathrm{d}s/\mathrm{d}u = 1/h`` with ``h = T/2``, matching powers of ``s`` gives a recurrence that starts at the highest
order:

```math
\label{eq:g}\tag{6}
g_K = \frac{c_K}{iW}, \qquad
g_k = \frac{1}{iW}\left(c_k - \frac{k+1}{h}\,g_{k+1}\right), \quad k = K-1, \dots, 0.
```

The map is then

```math
\label{eq:tau}\tag{7}
\tau(u) = \sigma\left(u + \operatorname{Re}\!\left[g(u)\,e^{iWu}\right] - D_0\right), \qquad
D_0 = \operatorname{Re}\,g(0),
```

so that ``\tau(0) = 0``. This is [`true_time`](@ref). No numerical integration is involved, so no error builds up along a
side. The size of the displacement is about ``d/W``: 2.9 ms for 1% wow at 33⅓ rpm.

The factor ``\sigma`` is 1 unless `fix_speed = true`. Then it is the measured platter speed divided by the
nominal speed, which slows down a recording made on a platter that turned too fast.

## The inverse map

Resampling needs the recording time ``u`` for a given true time ``t``. With ``t_0 = t/\sigma + D_0`` and
``q(u) = \operatorname{Re}[g(u)e^{iWu}]``, the equation to solve is ``u + q(u) = t_0``. [`record_time`](@ref) uses three
Newton steps from a first guess that is already close:

```math
\label{eq:newton}\tag{8}
u_0 = t_0 - q(t_0), \qquad
u_{n+1} = u_n - \frac{u_n + q(u_n) - t_0}{v(u_n)}.
```

The derivative in the denominator is the speed itself, by ``\eqref{eq:speed}`` and ``\eqref{eq:g}``. The first
guess is wrong by at most about ``d^2/W``, and each step takes an error ``\epsilon`` to about
``\tfrac12 dW\epsilon^2``. For 2% wow at 33⅓ rpm the errors are about ``10^{-4}``, ``5\times10^{-10}`` and
then below rounding error, so three steps are ample.
