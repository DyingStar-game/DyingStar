using System;
using Godot;

/// <summary>
/// One character's feet on the ground it stands on: what BodyIK (body_ik.gd, the modifier under its skeleton, which says why
/// and when) works out every frame, and what it keeps from one to the next. A frame goes Follow (Drive, then Look), then Pose.
///
/// A foot carries the body when it is still over the ground: its speed in the clip, the body's own and its turn added up. The
/// clips' heights cannot tell: their feet hang over it. What touches is then held at its place, the heel as it lands, the
/// ball as the heel rises, the tip past what the toes bend, in the frame of what the body stands in (the player's parent:
/// planet, building, vehicle), so nothing here goes through world coordinates but the rays.
///
/// The ground under a foot: what a ray down meets (floors, steps, crates, a vehicle's bed), else the slope the body itself
/// has gone over (LearnSlope: the client has no collision of the terrain, and reading its relief costs milliseconds).
///
/// Everything else is in the SKELETON's space: metres, +Y up the body, +Z ahead of it.
///
/// No GDScript twin: eight bodies walking took 2 ms of the main thread there (2026-12-25). Without this class the feet are the
/// clips' own.
/// </summary>
public partial class BodyFeetNative : RefCounted
{
    /// <summary>
    /// A foot carries the body while it moves over the ground slower than this (m/s) plus this share of the body's speed (the
    /// clips' feet slide by up to a third of it), and until it goes faster than CarryKeep times that.
    /// </summary>
    private const double CarryMps = 0.22, CarryShare = 0.35, CarryKeep = 1.7;
    /// <summary>Past this speed (m/s, a sprint) no foot is held in place: the clip's feet go another pace than the body.</summary>
    private const double HoldUpToMps = 3.4;
    /// <summary>Seconds a foot takes to come down to the ground, and to be let go of as it leaves.</summary>
    private const double DownS = 0.07, UpS = 0.12;
    /// <summary>
    /// How far (m) the body may go from a foot held in place, and how far (radians) it may turn over it, before the foot
    /// gives: walking it slides along, standing it takes a small step.
    /// </summary>
    private const double HoldReachM = 0.14, HoldTurn = 35.0 * Deg;
    /// <summary>
    /// That small step: how long it takes (s), a body that turns faster making it quicker down to the second, and how high (m) the
    /// foot is lifted.
    /// </summary>
    private const double StepS = 0.28, StepLeastS = 0.12, StepLiftM = 0.035;
    /// <summary>
    /// How far (radians) a standing body may turn over a foot that waits for the other one to be down: past it the foot turns along.
    /// </summary>
    private const double WaitTurn = 55.0 * Deg;
    /// <summary>
    /// A body that is this far (m) from where it was the frame before, and further than it goes in this long (s), has been put
    /// there: a teleport, or it walked on while nobody saw it. Its feet are not where they were held.
    /// </summary>
    private const double JumpM = 0.3, JumpS = 0.2;
    /// <summary>How fast (1/s) what is left of a hold fades once the foot is in the air.</summary>
    private const double LetGoRate = 9.0;
    /// <summary>Slowest speed (m/s) at which the body is walking rather than standing (CharacterAnimator.MOVE_EPSILON).</summary>
    private const double WalkingMps = 0.3;
    /// <summary>A leg is never pulled straighter than this share of its length.</summary>
    private const double Straightest = 0.995;
    /// <summary>
    /// How fast (1/s) the hips follow what the legs need: down, and back up standing, then walking, where they stay about as
    /// low from step to step and keep the clip's own rise and fall.
    /// </summary>
    private const double DropRate = 16.0, RiseRateStanding = 9.0, RiseRateWalking = 1.5;
    /// <summary>
    /// Walking, the leg left behind reaches by lifting its heel before the hips come down for it: how much (m) that spares the
    /// hips as the foot goes from the first Behind (m) behind them to the second, and how steep (radians) it stands at most.
    /// </summary>
    private const double HeelSparesM = 0.08, BehindFromM = 0.08, BehindToM = 0.28, SteepestFoot = 66.0 * Deg;
    /// <summary>Walking, a foot whose leg falls this short (m) of the ground has left it.</summary>
    private const double TooShortM = 0.008;
    /// <summary>How far (radians) a raised foot's toes bend: past it the foot stands on its tip, as a shoe does.</summary>
    private const double ToesBend = 34.0 * Deg;
    /// <summary>
    /// How far (radians) an ankle stretches past the rest pose, and how far it folds, unless the clip itself does more: a foot
    /// that asks for more leaves the ground, or lifts its heel up a steep slope.
    /// </summary>
    private const double Stretch = 34.0 * Deg, Fold = 30.0 * Deg;
    /// <summary>How far bare toes go past their joint, as a share of the way from the ankle to it (shoes are measured).</summary>
    private const double BareToes = 0.5;
    /// <summary>Steepest ground (radians) a foot lies flat on: past it, its sole keeps this tilt.</summary>
    private const double Steepest = 30.0 * Deg;
    /// <summary>
    /// A carrying foot less tilted than the first angle (radians) is laid flat, past the second (the heel rising at the end of
    /// a stride) it keeps the clip's: standing, the clips hold the feet some 7 degrees on tiptoe.
    /// </summary>
    private const double FlattenFrom = 9.0 * Deg, FlattenTo = 22.0 * Deg;
    /// <summary>
    /// The ray under a foot: from this high over the body's feet to this low under them (m), cast again once the foot has gone
    /// this far (m) or this long (s) after. A foot in the air also looks where it will be in this long (s): it rises to a step
    /// before it meets its edge.
    /// </summary>
    private const double RayUpM = 0.5, RayDownM = 0.55, RayEveryM = 0.04, RayEveryS = 0.3, LookAheadS = 0.08;
    /// <summary>
    /// The slope under the body is learned every this many metres it goes, the last ones counting the most (SlopeKeeps of
    /// their weight at each new one: the last half metre). What rises faster than SlopeMost (m per m) is a step. SlopeLevel:
    /// how little must be known of a direction for the ground to be taken for level that way.
    /// </summary>
    private const double SlopeEveryM = 0.06, SlopeKeeps = 0.88, SlopeMost = 1.0, SlopeLevel = 0.02;
    /// <summary>How fast (m/s) the ground under a foot may change height: a step's edge is climbed, not jumped.</summary>
    private const double GroundMps = 2.2;
    /// <summary>How fast (1/s) the ground's slope under a foot follows.</summary>
    private const double SlopeRate = 14.0;
    /// <summary>How far behind the ankle (m) the heel touches the ground.</summary>
    private const double HeelBackM = 0.05;
    /// <summary>The heel and the ball both touch while their heights over the ground are this close (m).</summary>
    private const double BothM = 0.004;
    /// <summary>
    /// How fast (m/s) the clip's own height over the ground is forgotten: its feet hang over it, by 2 to 7 cm from clip to
    /// clip, and that much is taken off a foot in the air too, or it would come down that far at every step.
    /// </summary>
    private const double FloatMps = 0.01;
    /// <summary>
    /// A foot of a clip whose feet are where a flat ground is (Grounded) is down once it is this low (m), and has left the ground
    /// once it is that high.
    /// </summary>
    private const double DownM = 0.003, LeftM = 0.006;
    private const double Deg = Math.PI / 180.0;
    private const int Heel = 0, Ball = 1;

    /// <summary>
    /// One leg: its bones, what was measured on the rest pose, and what is kept from frame to frame. A sole touches the ground
    /// by its heel or its ball.
    /// </summary>
    private sealed class Leg
    {
        public int Upper = -1, LowerBone = -1, Foot = -1, Toes = -1;
        public double UpperLength, LowerLength;
        public readonly Vector3[] Sole = new Vector3[2];  // where it touches, in the foot bone's space
        public Vector3 SoleUp = Vector3.Up;  // square to the sole, in the foot bone's space
        public Vector3 Ahead = Vector3.Back;  // where the foot points, in the foot bone's space
        public Vector3 Side = Vector3.Right;  // and the axis its heel rises about
        public Quaternion ToesRest = Quaternion.Identity;  // the toes in line with the foot
        public double Past;  // how far the tip is past the ball (m)
        public double RestAnkle = Math.PI * 0.5;  // the shin's angle with the foot, standing
        public readonly Vector3[] Was = new Vector3[2];  // the clip's sole, last frame
        public bool Carries;
        public double Behind;  // walking, how far (m) the foot is behind the hip
        public bool Left;  // the leg was too short to hold it down: in the air until it swings
        public double Weight;  // 0 in the air as the clip has it .. 1 on the ground
        public int Touches;  // the point held
        public Vector3 HeldAt;  // where that point is held and the foot points, in the parent's frame
        public Vector3 HeldAhead = Vector3.Back;
        public Vector3 Shift;  // how far the ankle is from the clip's, along the ground
        public double Turn;  // and the foot from its heading (radians about the body's up)
        public double Stepping = -1.0;  // how far in its small step, 0..1 (-1: none)
        public Vector3 StepShift;  // what that step undoes
        public double StepTurn;
        public bool Met;  // a ray met something under it: where, and how that lies, in the parent's frame
        public Vector3 MetAt;
        public Vector3 MetNormal = Vector3.Up;
        public Vector3 RayFrom = Vector3.Inf;  // where the foot was then, in the parent's frame, and how long ago (s)
        public double RayAge = double.PositiveInfinity;
        public Vector3 GroundAt;  // a point of the ground under it and its slope, in the skeleton's space
        public Vector3 GroundNormal = Vector3.Up;
        public double Ground;  // the ground's height under it and its slope, as they are followed
        public Vector3 Normal = Vector3.Up;
        public Vector3 Target;  // this frame's ankle
        public Basis Turned = Basis.Identity;  // and foot
        public readonly Vector3[] Shown = new Vector3[2];  // the sole as last shown: where a hold starts
        public Vector3 ShownAhead = Vector3.Back;  // and where it pointed
    }

    private readonly Leg[] _legs = { new Leg(), new Leg() };
    private int _hips = -1;
    private PhysicsRayQueryParameters3D _query;
    private PhysicsIntersectRayResult3D _hit;
    // This frame's body, said by Drive, and last frame's.
    private Transform3D _toParent = Transform3D.Identity;
    private Transform3D _wasToParent = Transform3D.Identity;
    private Vector3 _velocity;
    private double _yawRate;
    private double _mostDrop;
    private double _drop;
    private double _float;  // how high the clip's lowest foot hangs over the ground
    private double _grounded;  // see Grounded
    private long _parentId;
    private bool _fresh = true;  // nothing kept from the last frame: the first one after a rest
    // The ground's slope as the body has gone over it, in the parent's frame: how it rises (m per m, along it), the ways gone
    // and what was climbed on them (the sums of its least squares), and where the body was when it was last learned.
    private Vector3 _rise;
    private Basis _ways = new Basis(Vector3.Zero, Vector3.Zero, Vector3.Zero);
    private Vector3 _climbs;
    private Vector3 _slopeFrom;

    /// <summary>
    /// The legs of <paramref name="skeleton"/>, by the humanoid profile's bone names, and the ray reused by every foot (one of
    /// the caller's: <paramref name="query"/>, its mask set, and <paramref name="hit"/>). False when a leg lacks a bone.
    /// </summary>
    public bool Attach(Skeleton3D skeleton, PhysicsRayQueryParameters3D query, PhysicsIntersectRayResult3D hit)
    {
        _query = query;
        _hit = hit;
        _hips = skeleton.FindBone("Hips");
        for (int i = 0; i < 2; i++)
        {
            string side = i == 0 ? "Left" : "Right";
            Leg leg = _legs[i];
            leg.Upper = skeleton.FindBone(side + "UpperLeg");
            leg.LowerBone = skeleton.FindBone(side + "LowerLeg");
            leg.Foot = skeleton.FindBone(side + "Foot");
            leg.Toes = skeleton.FindBone(side + "Toes");
            if (_hips == -1 || leg.Upper == -1 || leg.LowerBone == -1 || leg.Foot == -1 || leg.Toes == -1)
            {
                return false;
            }
        }
        return true;
    }

    /// <summary>
    /// Measure the legs from the skeleton's rests. The rest pose stands on bare soles at height 0; the shoes under them go
    /// through the heights <paramref name="shoes"/> at the ankle (x) and at the toes' joint (y), their tip that far (z) past
    /// it (HumanBuilder.Baked.soles; zero: barefoot).
    /// </summary>
    public void Measure(Skeleton3D skeleton, Vector3 shoes)
    {
        foreach (Leg leg in _legs)
        {
            Vector3 hip = skeleton.GetBoneGlobalRest(leg.Upper).Origin;
            Vector3 knee = skeleton.GetBoneGlobalRest(leg.LowerBone).Origin;
            Transform3D foot = skeleton.GetBoneGlobalRest(leg.Foot);
            Vector3 toes = skeleton.GetBoneGlobalRest(leg.Toes).Origin;
            leg.UpperLength = hip.DistanceTo(knee);
            leg.LowerLength = knee.DistanceTo(foot.Origin);
            Basis toBone = foot.Basis.Orthonormalized().Inverse();
            double length = new Vector2(toes.X - foot.Origin.X, toes.Z - foot.Origin.Z).Length();
            var ball = new Vector3(toes.X, shoes.Y, toes.Z);
            Vector3 along = (ball - new Vector3(foot.Origin.X, shoes.X, foot.Origin.Z)).Normalized();
            leg.Sole[Heel] = toBone * (ball - along * (length + HeelBackM) - foot.Origin);
            leg.Sole[Ball] = toBone * (ball - foot.Origin);
            leg.SoleUp = toBone * along.Cross(Vector3.Up.Cross(along)).Normalized();
            leg.Ahead = toBone * along;
            leg.Side = toBone * Vector3.Up.Cross(along).Normalized();
            leg.Past = shoes.Z > 0.0 ? shoes.Z : length * BareToes;
            leg.RestAnkle = along.AngleTo(knee - foot.Origin);
            leg.ToesRest = skeleton.GetBoneRest(leg.Toes).Basis.GetRotationQuaternion();
        }
    }

    /// <summary>
    /// How far (0..1) the clip's own feet are right: some are made to be exactly where a flat ground is, on their heel, their sole,
    /// their ball, then their tip, or over it. Those are neither laid flat nor kept down as they leave: on flat ground they stay as
    /// they are, and elsewhere the ground alone is made up for.
    /// </summary>
    public void Grounded(double share) => _grounded = share;

    /// <summary>The feet are the clip's: the next frame starts from there.</summary>
    public void Rest() => _fresh = true;

    /// <summary>
    /// Once a frame, first: Drive then Look, for the skeleton that is at <paramref name="inPuppet"/> in
    /// <paramref name="puppet"/>, the child of the <paramref name="body"/> that goes <paramref name="going"/> (m/s, in its own
    /// axes: X right, -Z ahead).
    /// </summary>
    public void Follow(Node3D body, Node3D puppet, Transform3D inPuppet, PhysicsDirectSpaceState3D space, Vector3 going, double yawRate,
            double mostDrop, double radius, double delta)
    {
        Transform3D inBody = puppet.Transform * inPuppet;
        Node parent = body.GetParent();
        Drive(body.Transform * inBody, parent != null ? (long)parent.GetInstanceId() : 0L, inBody.Basis.Inverse() * going, yawRate, mostDrop);
        Look(space, body.GlobalTransform * inBody, radius, delta);
    }

    /// <summary>
    /// <paramref name="toParent"/>: the skeleton in the frame the body stands in (its parent
    /// <paramref name="parentId"/>), through local transforms only. <paramref name="velocity"/> (m/s) and
    /// <paramref name="yawRate"/> (radians/s): how the body moves over that ground, in the skeleton's axes.
    /// <paramref name="mostDrop"/>: how far (m) the hips may come down.
    /// </summary>
    public void Drive(Transform3D toParent, long parentId, Vector3 velocity, double yawRate, double mostDrop)
    {
        _wasToParent = _toParent;
        if (parentId != _parentId)
        {
            _parentId = parentId;
            // Another frame under the same feet (boarding, a building's threshold): what is held is where it is seen.
            Transform3D moved = toParent * _wasToParent.AffineInverse();
            _wasToParent = toParent;
            if (_fresh)  // the feet were not followed on the way (a ride, seated): the slope was another place's
            {
                ForgetSlope();
            }
            else
            {
                _rise = moved.Basis * _rise;
                _climbs = moved.Basis * _climbs;
                _ways = moved.Basis * _ways * moved.Basis.Transposed();
            }
            _slopeFrom = toParent.Origin;
            foreach (Leg leg in _legs)
            {
                leg.HeldAt = moved * leg.HeldAt;
                leg.HeldAhead = moved.Basis * leg.HeldAhead;
                leg.RayFrom = Vector3.Inf;
            }
        }
        else if (toParent.Origin.DistanceTo(_wasToParent.Origin) > JumpM + velocity.Length() * JumpS)
        {
            _fresh = true;
        }
        _toParent = toParent;
        _velocity = velocity;
        _yawRate = yawRate;
        _mostDrop = mostDrop;
        LearnSlope();
    }

    /// <summary>
    /// The ground's slope under the body, from the way the body has gone over it: the plane that fits what it climbed along
    /// the last steps, level across them when it has gone one way only.
    /// </summary>
    private void LearnSlope()
    {
        Vector3 gone = _toParent.Origin - _slopeFrom;
        Vector3 up = _toParent.Basis.Y.Normalized();
        double climbed = gone.Dot(up);
        Vector3 along = gone - up * climbed;
        double far = along.Length();
        if (far < SlopeEveryM)
        {
            return;
        }
        _slopeFrom = _toParent.Origin;
        if (far > 1.0)  // elsewhere: a teleport, a ride
        {
            ForgetSlope();
        }
        else if (Math.Abs(climbed) < far * SlopeMost)
        {
            along /= far;
            Basis known = _ways;
            for (int axis = 0; axis < 3; axis++)
            {
                Vector3 way = _ways[axis] * SlopeKeeps + along * along[axis];
                _ways[axis] = way;
                way[axis] += SlopeLevel;
                known[axis] = way;
            }
            _climbs = _climbs * SlopeKeeps + along * (climbed / far);
            _rise = known.Inverse() * _climbs;
        }
    }

    private void ForgetSlope()
    {
        _rise = Vector3.Zero;
        _climbs = Vector3.Zero;
        _ways = new Basis(Vector3.Zero, Vector3.Zero, Vector3.Zero);
    }

    /// <summary>
    /// Does the body stand on ground whose slope it cannot tell: nothing a ray meets under either foot, and no way gone yet?
    /// </summary>
    public bool AsksSlope() => !_fresh && !_legs[0].Met && !_legs[1].Met && _ways.X.X + _ways.Y.Y + _ways.Z.Z < SlopeLevel;

    /// <summary>
    /// The slope of the ground under the body, for one that has gone no way to learn it: how it rises (m per m along it, in
    /// the frame the body stands in). A few steps are worth more.
    /// </summary>
    public void TakeSlope(Vector3 rise)
    {
        _ways = Basis.Identity;
        _climbs = rise * (1.0 + SlopeLevel);
        _rise = rise;
    }

    /// <summary>The slope known now, as TakeSlope has it.</summary>
    public Vector3 Rise() => _rise;

    /// <summary>
    /// Look for the ground under each foot, once a frame after Drive: <paramref name="space"/> is asked with a ray down
    /// (<paramref name="toWorld"/>: the skeleton's space in the world); a foot over nothing takes the slope the body goes over,
    /// on whose plane its capsule, of <paramref name="radius"/> (m), rests. A foot that stays where it is asks nothing.
    /// </summary>
    public void Look(PhysicsDirectSpaceState3D space, Transform3D toWorld, double radius, double delta)
    {
        Transform3D fromParent = _toParent.AffineInverse();
        Vector3 slope = (fromParent.Basis * (_toParent.Basis.Y.Normalized() - _rise)).Normalized();
        var level = new Vector3(0.0, PlaneHeight(slope, radius, 0.0, 0.0), 0.0);
        foreach (Leg leg in _legs)
        {
            Vector3 middle = (leg.Shown[Heel] + leg.Shown[Ball]) * 0.5;
            Vector3 here = _toParent * new Vector3(middle.X, 0.0, middle.Z);
            leg.RayAge += delta;
            if (space != null && (leg.RayAge > RayEveryS || here.DistanceSquaredTo(leg.RayFrom) > RayEveryM * RayEveryM))
            {
                leg.RayAge = 0.0;
                leg.RayFrom = here;
                leg.Met = false;
                Cast(leg, space, toWorld, middle);
                if (!leg.Carries && SpeedOf(_velocity) > WalkingMps)
                {
                    Cast(leg, space, toWorld, middle + _velocity * LookAheadS);
                }
            }
            leg.GroundAt = leg.Met ? fromParent * leg.MetAt : level;
            leg.GroundNormal = leg.Met ? fromParent.Basis * leg.MetNormal : slope;
        }
    }

    /// <summary>
    /// One ray down at <paramref name="at"/> (skeleton's space): what it meets is the leg's ground, unless higher ground was
    /// met already.
    /// </summary>
    private void Cast(Leg leg, PhysicsDirectSpaceState3D space, Transform3D toWorld, Vector3 at)
    {
        Vector3 up = toWorld.Basis.Y.Normalized();
        Vector3 under = toWorld * new Vector3(at.X, 0.0, at.Z);
        _query.From = under + up * RayUpM;
        _query.To = under - up * RayDownM;
        if (!space.IntersectRayInto(_query, _hit))
        {
            return;
        }
        Vector3 hitAt = _hit.Position;
        Vector3 facing = _hit.Normal;
        GodotObject collider = _hit.Collider;
        if (collider is RigidBody3D || collider is AnimatableBody3D)
        {
            // A truck, a lift: moved every frame, they are drawn where the physics has them only at its next step.
            var solid = (Transform3D)PhysicsServer3D.BodyGetState(_hit.ColliderRid, PhysicsServer3D.BodyState.Transform);
            Transform3D drawn = ((Node3D)collider).GlobalTransform;
            Basis back = solid.Basis.Inverse();
            hitAt = drawn.Origin + drawn.Basis * (back * (hitAt - solid.Origin));
            facing = drawn.Basis * (back * facing);
        }
        var met = new Vector3(at.X, (hitAt - under).Dot(up), at.Z);
        if (leg.Met && (_toParent.AffineInverse() * leg.MetAt).Y >= met.Y)
        {
            return;
        }
        Vector3 normal = toWorld.Basis.Orthonormalized().Inverse() * facing;
        leg.Met = true;
        leg.MetAt = _toParent * met;
        // An edge or a face is not something to stand on: its height alone.
        leg.MetNormal = _toParent.Basis * (normal.Y > 0.5 ? normal : Vector3.Up);
    }

    /// <summary>
    /// Pose the hips, the legs and the toes of <paramref name="skeleton"/> over the clip it holds. <paramref name="stance"/>:
    /// how far apart a body standing still keeps its feet, as a share of the clip's stance.
    /// </summary>
    public void Pose(Skeleton3D skeleton, double delta, double stance)
    {
        Transform3D fromParent = _toParent.AffineInverse();
        double speed = SpeedOf(_velocity);
        double need = 0.0;
        Span<Transform3D> feet = stackalloc Transform3D[2];
        double lowest = double.PositiveInfinity;
        Vector3 under = skeleton.GetBoneGlobalPose(_hips).Origin;
        double apart = Mathf.Lerp(stance, 1.0, Mathf.SmoothStep(0.0, WalkingMps, speed));
        for (int i = 0; i < 2; i++)
        {
            Leg leg = _legs[i];
            Transform3D foot = skeleton.GetBoneGlobalPose(leg.Foot);
            foot.Basis = foot.Basis.Orthonormalized();
            foot.Origin.X = Mathf.Lerp(under.X, foot.Origin.X, apart);
            foot.Origin.Z = Mathf.Lerp(under.Z, foot.Origin.Z, apart);
            feet[i] = foot;
            lowest = Math.Min(lowest, Math.Min((foot * leg.Sole[Heel]).Y, (foot * leg.Sole[Ball]).Y) - _grounded * OwnTip(leg, foot));
        }
        _float = _fresh ? lowest : Math.Min(_float + FloatMps * delta, lowest);
        for (int i = 0; i < 2; i++)
        {
            Leg leg = _legs[i];
            Transform3D foot = feet[i];
            if (_fresh)
            {
                Start(leg, foot);
            }
            Carry(leg, foot, speed, delta);
            Lay(leg, foot, fromParent, delta);
            Hold(leg, foot, fromParent, speed, delta);
            Place(leg, foot, delta);
            Vector3 hip = skeleton.GetBoneGlobalPose(leg.Upper).Origin;
            double wants = DropFor(hip, leg.Target, (leg.UpperLength + leg.LowerLength) * Straightest);
            leg.Behind = 0.0;
            if (speed > WalkingMps)
            {
                leg.Behind = ((hip.X - leg.Target.X) * _velocity.X + (hip.Z - leg.Target.Z) * _velocity.Z) / speed;
                wants = Math.Max(0.0, wants - HeelSparesM * Mathf.SmoothStep(BehindFromM, BehindToM, leg.Behind));
            }
            need = Math.Max(need, wants * leg.Weight);
        }
        need = Math.Min(need, _mostDrop);
        double rate = need > _drop ? DropRate : (speed > WalkingMps ? RiseRateWalking : RiseRateStanding);
        _drop = _fresh ? need : Mathf.Lerp(_drop, need, 1.0 - Math.Exp(-rate * delta));
        _fresh = false;
        Reach(skeleton);
    }

    /// <summary>The first frame after a rest: the leg as the clip has it.</summary>
    private void Start(Leg leg, Transform3D foot)
    {
        for (int point = 0; point < 2; point++)
        {
            leg.Was[point] = foot * leg.Sole[point];
            leg.Shown[point] = leg.Was[point];
        }
        leg.ShownAhead = foot.Basis * leg.Ahead;
        leg.Shift = Vector3.Zero;
        leg.Turn = 0.0;
        leg.Carries = false;
        leg.Left = false;
        leg.Stepping = -1.0;
        leg.Ground = leg.GroundAt.Y;
        leg.Normal = leg.GroundNormal;
        _wasToParent = _toParent;
    }

    /// <summary>
    /// Does this leg carry the body now? What touches the ground, the lowest of its heel and its ball, is still over it when
    /// what the clip, the walk and the turn of the body each give it cancel out. A body that turns on the spot over feet its clip
    /// leaves alone stands on them all the same: they step after it (Give).
    /// </summary>
    private void Carry(Leg leg, Transform3D foot, double speed, double delta)
    {
        Vector3 heel = foot * leg.Sole[Heel];
        Vector3 ball = foot * leg.Sole[Ball];
        int lower = ball.Y < heel.Y ? Ball : Heel;
        Vector3 low = lower == Ball ? ball : heel;
        Vector3 inClip = (low - leg.Was[lower]) / delta;
        double slides = SpeedOf(inClip + _velocity + new Vector3(_yawRate * low.Z, 0.0, -_yawRate * low.X));
        if (speed < WalkingMps)
        {
            slides = Math.Min(slides, SpeedOf(inClip));
        }
        leg.Was[Heel] = heel;
        leg.Was[Ball] = ball;
        double still = (CarryMps + CarryShare * speed) * (leg.Carries ? CarryKeep : 1.0);
        bool carries = slides < still && _grounded * (low.Y - OwnTip(leg, foot) - _float) < (leg.Carries ? LeftM : DownM);
        leg.Left = leg.Left && carries;
        carries = carries && !leg.Left && leg.Stepping < 0.0;
        if (carries && !leg.Carries)
        {
            // Set down: what was left of the last hold included.
            leg.HeldAt = HeldFrom(leg, leg.Touches, foot.Origin, new Basis(Vector3.Up, leg.Turn) * foot.Basis);
            leg.HeldAhead = _wasToParent.Basis * leg.ShownAhead;
        }
        leg.Carries = carries;
        leg.Weight = Mathf.MoveToward(leg.Weight, carries || leg.Stepping >= 0.0 ? 1.0 : 0.0, delta / (carries ? DownS : UpS));
    }

    /// <summary>How the foot lies: turned as it is held, its sole on the ground's slope as far as it carries.</summary>
    private void Lay(Leg leg, Transform3D foot, Transform3D fromParent, double delta)
    {
        Vector3 ahead = foot.Basis * leg.Ahead;
        if (leg.Stepping >= 0.0)
        {
            leg.Turn = leg.StepTurn * (1.0 - Mathf.SmoothStep(0.0, 1.0, leg.Stepping));
        }
        else if (leg.Carries)
        {
            Vector3 kept = fromParent.Basis * leg.HeldAhead;
            leg.Turn = Mathf.AngleDifference(Math.Atan2(ahead.X, ahead.Z), Math.Atan2(kept.X, kept.Z));
        }
        else
        {
            leg.Turn *= Math.Exp(-LetGoRate * delta);
        }
        leg.Normal = leg.Normal.Lerp(leg.GroundNormal, 1.0 - Math.Exp(-SlopeRate * delta)).Normalized();
        Basis turned = new Basis(Vector3.Up, leg.Turn) * foot.Basis;
        Vector3 up = turned * leg.SoleUp;
        double flat = (1.0 - Mathf.SmoothStep(FlattenFrom, FlattenTo, up.AngleTo(Vector3.Up))) * (1.0 - _grounded);
        double tilt = leg.Weight * Math.Min(1.0, Steepest / Math.Max(leg.Normal.AngleTo(Vector3.Up), 1e-4));
        leg.Turned = Towards(Vector3.Up, leg.Normal, tilt) * Towards(up, Vector3.Up, flat * leg.Weight) * turned;
        leg.ShownAhead = turned * leg.Ahead;
    }

    /// <summary>Keep what touches the ground where it was set down; bring the foot back under the clip's once it does not carry.</summary>
    private void Hold(Leg leg, Transform3D foot, Transform3D fromParent, double speed, double delta)
    {
        if (leg.Stepping >= 0.0)
        {
            leg.Stepping += delta / Math.Clamp(HoldTurn / Math.Max(Math.Abs(_yawRate), 1e-3), StepLeastS, StepS);
            leg.Shift = leg.StepShift * (1.0 - Mathf.SmoothStep(0.0, 1.0, leg.Stepping));
            if (leg.Stepping >= 1.0)
            {
                leg.Stepping = -1.0;
            }
        }
        else if (leg.Carries && speed < HoldUpToMps)
        {
            double over = Over(leg, Ball) - Over(leg, Heel);
            int touches = Math.Abs(over) < BothM ? leg.Touches : (over > 0.0 ? Heel : Ball);
            if (touches != leg.Touches)
            {
                // The heel leaves the ground, the ball stays: it is held from where it was.
                leg.Touches = touches;
                leg.HeldAt = HeldFrom(leg, touches, foot.Origin, leg.Turned);
            }
            leg.Shift = fromParent * leg.HeldAt - leg.Turned * leg.Sole[touches] - foot.Origin;
            if (touches == Ball)  // up on its tip, that is what stays: the ball goes ahead over it
            {
                double past = Math.Max(0.0, Steep(leg) - ToesBend);
                leg.Shift += (leg.Turned * leg.Ahead).Slide(Vector3.Up).Normalized() * (_grounded * leg.Past * (1.0 - Math.Cos(past)));
            }
            leg.Shift.Y = 0.0;
            if (leg.Shift.Length() > HoldReachM || Math.Abs(leg.Turn) > HoldTurn)
            {
                Give(leg, foot, speed);
            }
        }
        else
        {
            leg.Shift *= Math.Exp(-LetGoRate * delta);
        }
    }

    /// <summary>
    /// Where a point of the sole that touches from now on is held, in the parent's frame: where it was last seen, or where it is now
    /// (the clip's <paramref name="ankle"/>, the foot <paramref name="turned"/> as it lies) when the clip's feet are right (Grounded).
    /// </summary>
    private Vector3 HeldFrom(Leg leg, int point, Vector3 ankle, Basis turned) =>
        (_wasToParent * leg.Shown[point]).Lerp(_toParent * (ankle + leg.Shift + turned * leg.Sole[point]), _grounded);

    /// <summary>How high (m) that point of the sole is over the ground's plane when the ankle is at the ground's height.</summary>
    private static double Over(Leg leg, int point)
    {
        Vector3 at = leg.Turned * leg.Sole[point];
        return at.Y + (leg.Normal.X * at.X + leg.Normal.Z * at.Z) / leg.Normal.Y;
    }

    /// <summary>
    /// The body has gone too far from a foot held in place, or turned too far over it: walking, the foot slides along at that
    /// distance; standing, it takes a small step back under the body, once the other foot stands. While it waits for that, it turns
    /// with the body past WaitTurn.
    /// </summary>
    private void Give(Leg leg, Transform3D foot, double speed)
    {
        double most = HoldTurn;
        if (speed < WalkingMps)
        {
            Leg other = leg == _legs[0] ? _legs[1] : _legs[0];
            if (other.Stepping < 0.0 && other.Carries)
            {
                leg.Stepping = 0.0;
                leg.StepShift = leg.Shift;
                leg.StepTurn = leg.Turn;
                leg.Carries = false;
                return;
            }
            most = WaitTurn;
            if (Math.Abs(leg.Turn) <= most)
            {
                return;
            }
        }
        leg.Shift = leg.Shift.LimitLength(HoldReachM);
        leg.HeldAt = _toParent * (foot.Origin + leg.Shift + leg.Turned * leg.Sole[leg.Touches]);
        leg.HeldAhead = _toParent.Basis * (new Basis(Vector3.Up, Math.Clamp(leg.Turn, -most, most) - leg.Turn) * leg.ShownAhead);
    }

    /// <summary>
    /// Where the ankle goes: the sole's lowest point on the ground as far as the foot carries, at the clip's height over it
    /// otherwise.
    /// </summary>
    private void Place(Leg leg, Transform3D foot, double delta)
    {
        Vector3 at = foot.Origin + leg.Shift;
        double under = leg.GroundAt.Y - (leg.GroundNormal.X * (at.X - leg.GroundAt.X)
                + leg.GroundNormal.Z * (at.Z - leg.GroundAt.Z)) / leg.GroundNormal.Y;
        leg.Ground = Mathf.MoveToward(leg.Ground, under, GroundMps * delta);
        double high = Math.Min((foot * leg.Sole[Heel]).Y, (foot * leg.Sole[Ball]).Y) - _float;
        double want = high * (1.0 - leg.Weight) + _grounded * (high - OwnTip(leg, foot)) * leg.Weight;
        if (leg.Stepping >= 0.0)
        {
            want += Math.Sin(Math.PI * Math.Clamp(leg.Stepping, 0.0, 1.0)) * StepLiftM;
        }
        leg.Target = new Vector3(at.X, leg.Ground + want - Math.Min(Over(leg, Heel), Over(leg, Ball)) + OnTip(leg, Steep(leg)), at.Z);
        leg.Shown[Heel] = leg.Target + leg.Turned * leg.Sole[Heel];
        leg.Shown[Ball] = leg.Target + leg.Turned * leg.Sole[Ball];
    }

    /// <summary>The hips down, then each leg to its foot.</summary>
    private void Reach(Skeleton3D skeleton)
    {
        Vector3 down = _drop > 1e-4 ? new Vector3(0.0, -_drop, 0.0) : Vector3.Zero;  // the hips and the thighs, or neither
        // Read before the hips move: the thighs hang from them.
        Span<Transform3D> uppers = stackalloc Transform3D[2];
        Span<Transform3D> lowers = stackalloc Transform3D[2];
        Span<Transform3D> feet = stackalloc Transform3D[2];
        for (int i = 0; i < 2; i++)
        {
            feet[i] = skeleton.GetBoneGlobalPose(_legs[i].Foot).Translated(down);
            uppers[i] = skeleton.GetBoneGlobalPose(_legs[i].Upper).Translated(down);
            lowers[i] = skeleton.GetBoneGlobalPose(_legs[i].LowerBone).Translated(down);
        }
        if (_drop > 1e-4)
        {
            skeleton.SetBoneGlobalPose(_hips, skeleton.GetBoneGlobalPose(_hips).Translated(down));
        }
        for (int i = 0; i < 2; i++)
        {
            Leg leg = _legs[i];
            Vector3 ankle = feet[i].Origin;
            LiftHeel(leg, uppers[i].Origin);
            if (leg.Behind > BehindFromM && leg.Target.DistanceTo(uppers[i].Origin) > leg.UpperLength + leg.LowerLength + TooShortM)
            {
                leg.Left = true;
            }
            Vector3 pole = KneeTowards(uppers[i].Origin, lowers[i].Origin, ankle, leg.Turned * leg.Ahead, 1.0 - _grounded);
            Vector3 ankleInShin = lowers[i].AffineInverse() * ankle;
            (Transform3D upper, Transform3D lower) = Bend(uppers[i], lowers[i], ankle, leg.Target, pole);
            double own = (feet[i].Basis * leg.Ahead).AngleTo(lowers[i].Origin - ankle);
            if (EaseAnkle(leg, lower.Origin, lower * ankleInShin, own))
            {
                (upper, lower) = Bend(uppers[i], lowers[i], ankle, leg.Target, pole);
            }
            skeleton.SetBoneGlobalPose(leg.Upper, upper);
            skeleton.SetBoneGlobalPose(leg.LowerBone, lower);
            skeleton.SetBoneGlobalPose(leg.Foot, new Transform3D(leg.Turned, lower * ankleInShin));
            // The toes in line with the foot, or flat on the ground under a raised heel as far as they bend.
            if (leg.Weight > 0.0)
            {
                Vector3 side = leg.Turned.Inverse() * leg.Normal.Cross(leg.Turned * leg.Ahead).Normalized();
                Quaternion flat = new Quaternion(side, -Math.Clamp(Steep(leg), 0.0, ToesBend)) * leg.ToesRest;
                skeleton.SetBonePoseRotation(leg.Toes, skeleton.GetBonePoseRotation(leg.Toes).Slerp(flat, leg.Weight));
            }
        }
    }

    /// <summary>
    /// Turn a carrying foot up over its ball, then over its tip, as far as its leg is too short, the hips where they are; no
    /// further than its ankle stretches.
    /// </summary>
    private void LiftHeel(Leg leg, Vector3 hip)
    {
        if (leg.Weight <= 0.0)
        {
            return;
        }
        double reach = (leg.UpperLength + leg.LowerLength) * Straightest;
        for (int over = 0; over < 2; over++)
        {
            double bend = over == 0 ? ToesBend : SteepestFoot;
            Vector3 ahead = leg.Turned * leg.Ahead;
            Vector3 side = leg.Normal.Cross(ahead).Normalized();
            double steep = Steep(leg);
            if (steep >= bend)
            {
                continue;
            }
            Vector3 pivot = leg.Target + leg.Turned * leg.Sole[Ball];
            if (over == 1)
            {
                pivot += ahead.Rotated(side, -ToesBend) * leg.Past;
            }
            double lift = HeelLift(hip - pivot, leg.Target - pivot, side, reach);
            if (lift <= 0.0)
            {
                return;
            }
            double stretch = Stretch - (ahead.AngleTo(hip - leg.Target) - leg.RestAnkle);
            var turned = new Basis(side, Math.Min(lift, Math.Min(bend - steep, Math.Max(stretch, 0.0))) * leg.Weight);
            leg.Target = pivot + turned * (leg.Target - pivot);
            leg.Turned = turned * leg.Turned;
        }
    }

    /// <summary>
    /// Keep the angle of the shin (<paramref name="knee"/> to <paramref name="ankle"/>, as solved) and the foot within what an
    /// ankle does, or what the clip has it do (<paramref name="own"/>, radians): a foot in the air follows its shin, a
    /// carrying one lifts its heel. Says whether the ankle has moved for it.
    /// </summary>
    private static bool EaseAnkle(Leg leg, Vector3 knee, Vector3 ankle, double own)
    {
        Vector3 ahead = leg.Turned * leg.Ahead;
        double bent = ahead.AngleTo(knee - ankle);
        double past = Math.Max(0.0, bent - Math.Max(leg.RestAnkle + Stretch, own)) + Math.Min(0.0, bent - Math.Min(leg.RestAnkle - Fold, own));
        if (past == 0.0)
        {
            return false;
        }
        Vector3 side = leg.Turned * leg.Side;
        if (leg.Weight <= 0.0 || past > 0.0)
        {
            leg.Turned = new Basis(side, -past * (1.0 - leg.Weight)) * leg.Turned;
            return false;
        }
        Vector3 ball = leg.Target + leg.Turned * leg.Sole[Ball];
        var turned = new Basis(side, Math.Min(-past, Math.Max(SteepestFoot - Steep(leg), 0.0)));
        leg.Target = ball + turned * (leg.Target - ball);
        leg.Turned = turned * leg.Turned;
        return true;
    }

    /// <summary>How steep (radians) a foot stands over the ground's slope, its heel up.</summary>
    private static double Steep(Leg leg) => Math.Asin(Math.Clamp(-leg.Normal.Dot(leg.Turned * leg.Ahead), -1.0, 1.0));

    /// <summary>How much lower (m) than its ball the clip has the tip of a foot, its toes bent as far as they go.</summary>
    private static double OwnTip(Leg leg, Transform3D foot) =>
        leg.Past * Math.Sin(Math.Max(0.0, Math.Asin(Math.Clamp(-(foot.Basis * leg.Ahead).Y, -1.0, 1.0)) - ToesBend));

    /// <summary>How much higher (m) a carrying foot standing that steep (radians) is on its tip than it would be on its ball.</summary>
    private static double OnTip(Leg leg, double steep) => steep > ToesBend ? leg.Past * Math.Sin(steep - ToesBend) * leg.Weight : 0.0;

    /// <summary>
    /// The thigh and the shin that put the ankle on <paramref name="target"/>, the knee bent towards <paramref name="pole"/>,
    /// from their poses now and where the ankle is now: WristRaise.reach, for a leg.
    /// </summary>
    private static (Transform3D, Transform3D) Bend(Transform3D upper, Transform3D lower, Vector3 ankle, Vector3 target, Vector3 pole)
    {
        Vector3 hip = upper.Origin;
        double upperLength = hip.DistanceTo(lower.Origin);
        double lowerLength = lower.Origin.DistanceTo(ankle);
        if (upperLength < 1e-6 || lowerLength < 1e-6)
        {
            return (upper, lower);
        }
        Vector3 span = target - hip;
        double length = span.Length();
        double far = Math.Clamp(length, 1e-6, upperLength + lowerLength);
        Vector3 along = length > 1e-6 ? span / length : Vector3.Forward;
        Vector3 bend = pole - hip - along * (pole - hip).Dot(along);
        bend = bend.Length() > 1e-6 ? bend.Normalized() : along.Cross(Vector3.Right).Normalized();
        double cos = Math.Clamp((upperLength * upperLength + far * far - lowerLength * lowerLength) / (2.0 * upperLength * far), -1.0, 1.0);
        Vector3 knee = hip + along * upperLength * cos + bend * upperLength * Math.Sqrt(1.0 - cos * cos);
        var swing = new Basis(Arc((lower.Origin - hip) / upperLength, (knee - hip).Normalized()));
        // The shin rides the thigh's swing, then swings itself onto the line knee -> target.
        Vector3 shinNow = swing * ((ankle - lower.Origin) / lowerLength);
        var fold = new Basis(Arc(shinNow, (target - knee).Normalized()));
        return (new Transform3D(swing * upper.Basis, hip), new Transform3D(fold * (swing * lower.Basis), knee));
    }

    /// <summary>The shortest turn from one unit vector to the other; none when they are in line.</summary>
    private static Quaternion Arc(Vector3 from, Vector3 to)
    {
        if (from.LengthSquared() < 1e-12 || to.LengthSquared() < 1e-12 || from.Dot(to) > 1.0 - 1e-15)
        {
            return Quaternion.Identity;
        }
        if (from.Dot(to) < -1.0 + 1e-12)
        {
            return new Quaternion(from.Cross(Math.Abs(from.Y) < 0.9 ? Vector3.Up : Vector3.Right).Normalized(), Math.PI);
        }
        return new Quaternion(from, to);
    }

    /// <summary>The turn that takes a unit vector that share (0..1) of the way to another.</summary>
    private static Basis Towards(Vector3 from, Vector3 to, double share) =>
        share <= 0.0 || from.Dot(to) > 1.0 - 1e-12 ? Basis.Identity
            : new Basis(Quaternion.Identity.Slerp(new Quaternion(from, to), share));

    /// <summary>
    /// Where the knee bends to: as the clip bends it, and ahead of the foot (<paramref name="ahead"/>) as far as the leg is
    /// straight, where the clip says nothing (<paramref name="guessed"/>, 0..1: 0 when it does say). A point in front of the leg.
    /// </summary>
    private static Vector3 KneeTowards(Vector3 hip, Vector3 knee, Vector3 ankle, Vector3 ahead, double guessed)
    {
        Vector3 along = (ankle - hip).Normalized();
        Vector3 bend = knee - hip - along * (knee - hip).Dot(along);
        return (hip + ankle) * 0.5 + (bend * 20.0 + new Vector3(ahead.X, 0.0, ahead.Z).Normalized() * (0.35 * guessed));
    }

    /// <summary>How fast (m/s) that velocity goes over the ground.</summary>
    private static double SpeedOf(Vector3 velocity) => Math.Sqrt(velocity.X * velocity.X + velocity.Z * velocity.Z);

    /// <summary>
    /// Height of a slope of normal <paramref name="slope"/> at (<paramref name="x"/>, <paramref name="z"/>), over the feet of a
    /// body whose capsule, of <paramref name="radius"/> (m), rests on it: on a slope a capsule touches with its side, and its
    /// bottom hangs over the ground.
    /// </summary>
    private static double PlaneHeight(Vector3 slope, double radius, double x, double z) =>
        slope.Y < 0.3 ? 0.0 : -(slope.X * x + slope.Z * z) / slope.Y - radius * (1.0 / slope.Y - 1.0);

    /// <summary>
    /// How far (radians, about <paramref name="side"/>) a foot turns over its ball for the ankle to come within
    /// <paramref name="reach"/> (m) of the hip: <paramref name="hip"/> and <paramref name="ankle"/> are taken from the ball. 0
    /// when it is already.
    /// </summary>
    public double HeelLift(Vector3 hip, Vector3 ankle, Vector3 side, double reach)
    {
        if (hip.DistanceSquaredTo(ankle) <= reach * reach)
        {
            return 0.0;
        }
        double across = side.Dot(hip - ankle);
        Vector3 upLeg = hip - side * side.Dot(hip);
        Vector3 upFoot = ankle - side * side.Dot(ankle);
        double closest = (upLeg.LengthSquared() + upFoot.LengthSquared() - reach * reach + across * across)
                / Math.Max(2.0 * upLeg.Length() * upFoot.Length(), 1e-6);
        double between = upFoot.SignedAngleTo(upLeg, side);
        return Math.CopySign(Math.Max(0.0, Math.Abs(between) - Math.Acos(Math.Clamp(closest, -1.0, 1.0))), between);
    }

    /// <summary>
    /// How far (m) the hip at <paramref name="hip"/> must come down for a leg of <paramref name="reach"/> (m) to have its ankle
    /// at <paramref name="ankle"/>: 0 when it reaches.
    /// </summary>
    public double DropFor(Vector3 hip, Vector3 ankle, double reach)
    {
        double awaySquared = (ankle.X - hip.X) * (ankle.X - hip.X) + (ankle.Z - hip.Z) * (ankle.Z - hip.Z);
        return Math.Max(0.0, hip.Y - ankle.Y - Math.Sqrt(Math.Max(reach * reach - awaySquared, 0.0)));
    }

    /// <summary>What the tests ask of leg <paramref name="side"/> (0 left, 1 right), as Pose left it.</summary>
    public Godot.Collections.Dictionary LegNow(int side)
    {
        Leg leg = _legs[side];
        return new Godot.Collections.Dictionary
        {
            ["upper"] = leg.Upper, ["lower"] = leg.LowerBone, ["foot"] = leg.Foot, ["toes"] = leg.Toes,
            ["heel"] = leg.Sole[Heel], ["ball"] = leg.Sole[Ball], ["ahead"] = leg.Ahead, ["past"] = leg.Past,
            ["rest_ankle"] = leg.RestAnkle, ["toes_rest"] = leg.ToesRest, ["carries"] = leg.Carries, ["weight"] = leg.Weight,
            ["target"] = leg.Target, ["met"] = leg.Met, ["ground_at"] = leg.GroundAt, ["ground_normal"] = leg.GroundNormal,
        };
    }

    /// <summary>How far (m) the hips have come down.</summary>
    public double Drop() => _drop;
}
