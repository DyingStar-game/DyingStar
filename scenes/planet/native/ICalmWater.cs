/// <summary>What the reliefs ask of a body's rivers: 0 from the water to nearM metres of its edge, 1 beyond farM and without any
/// river. (x, y, z): unit direction.</summary>
internal interface ICalmWater
{
    double CalmD(double x, double y, double z, double nearM, double farM);
}
