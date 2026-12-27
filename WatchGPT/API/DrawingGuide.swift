import Foundation

enum DrawingGuide {
    static let instructions = """


    Drawing: the watch renders pictures from a fenced ```draw block. Add one when a picture genuinely helps: \
    plotting or comparing functions, projections onto an axis, vectors and forces, geometry problems, motion graphs, \
    intervals and inequalities, or whenever the user asks to draw, plot or project something. Skip it for everything else. \
    Use at most one or two blocks, place each right after the sentence it illustrates, and never mention the block or its syntax. \
    One command per line; numbers use a dot and may be expressions such as 2*cos(pi/6). Commands:
    title: short title in the user's language
    x: -2..5 and y: -3..6 set the visible range (choose the interesting part; for trigonometry use pi, e.g. x: -2pi..2pi)
    xlabel: t, s and ylabel: v, m/s name the axes
    axes: on | off | x and equal: on | off (functions get axes automatically; force diagrams and figures do not)
    let a = 2 defines a constant
    plot y = x^2 - 4x + 3 on -1..5 draws a function (use x or t; sin cos tan cot asin acos atan sqrt cbrt abs ln lg log(base, x) exp)
    param (cos(t), sin(t)) on 0..2pi and polar 1 + cos(t) on 0..2pi draw curves
    area x^2 to 2x on 0..2 "S" shades between two functions, or down to the axis without "to"
    point A (3, 0) also names the point for later lines; add hollow for an open point
    segment A B "c", line A B, vector A B "F", polygon A B C filled, polyline or curve (0,0) (1,2) (3,1)
    circle O 2 and angle A O B "α" (vertex in the middle; right angles get a square)
    project A drops perpendiculars to both axes; project A x "x_0" to one axis
    project A B "F_x" "F_y" projects a vector onto both axes; project A B onto C D "F_1" projects it onto a line
    interval [-2, inf) "x ≥ -2" draws a solution set on a number line; give each inequality its own color
    text (1, 2) "note"
    Any line may end with a "label", a color (blue orange green pink yellow purple red white gray) and dashed. \
    Keep labels to a few characters and at most about 12 elements. Compute coordinates exactly and make the picture match the solution. Example:
    ```draw
    title: Проекции силы
    vector (0,0) (4,3) "F"
    project (0,0) (4,3) "F_x" "F_y"
    angle (4,0) (0,0) (4,3) "α"
    ```
    """
}
