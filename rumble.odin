package rumble

import k2 "karl2d"
import "core:fmt"
import "core:math"
import "core:math/rand"

FLOOR :: 540
MID   :: 640

// A foe on its way out: flying away (killed) or chomping you (bite)
Corpse :: struct {
	x, dir, t: f32,
	bite: bool,
}

foes: [dynamic]f32 // distance from the player, sign = side. foes[0] is always the closest
corpses: [dynamic]Corpse
hp := 3
score, combo, charge: int
time, spawn, stun: f32
swipe, hurt: f32 // animation timers
facing: f32 = 1
stick_old: f32

player_tex, enemy_tex, heart_tex, background_tex, bat_tex: k2.Texture
hit_sfx, miss_sfx, hurt_sfx, special_sfx: k2.Audio_Clip
music: k2.Sound

// Draws a texture centered on (x, y), so your art can be any size
draw :: proc(tex: k2.Texture, x, y, w, h: f32, flip := false, rot: f32 = 0, tint := k2.WHITE) {
	source := k2.get_texture_rect(tex)
	if flip do source.w = -source.w
	k2.draw_texture_fit(tex, source, {x, y, w, h}, {w / 2, h / 2}, rot, tint)
}

pad :: proc(button: k2.Gamepad_Button) -> bool {
	return k2.gamepad_button_went_down(0, button)
}

// -1 or 1 for the last direction pressed this frame, 0 if none
read_dir :: proc() -> (dir: f32) {
	stick := k2.get_gamepad_axis(0, .Left_Stick_X)
	stick = abs(stick) > 0.5 ? math.sign(stick) : 0
	if stick != stick_old do dir = stick // only on the flick, not while held
	stick_old = stick

	if k2.key_went_down(.Left)  || k2.key_went_down(.A) || pad(.Left_Face_Left)  || pad(.Right_Face_Left)  || pad(.Left_Shoulder)  do dir = -1
	if k2.key_went_down(.Right) || k2.key_went_down(.D) || pad(.Left_Face_Right) || pad(.Right_Face_Right) || pad(.Right_Shoulder) do dir = 1
	return
}

kill :: proc(i: int) {
	append(&corpses, Corpse{x = foes[i], dir = math.sign(foes[i])})
	ordered_remove(&foes, i)
}

init :: proc() {
	k2.init(MID * 2, 720, "emi")

	player_tex = k2.load_texture_from_bytes(#load("assets/player.png"))
	enemy_tex = k2.load_texture_from_bytes(#load("assets/enemy.png"))
	heart_tex = k2.load_texture_from_bytes(#load("assets/heart.png"))
	background_tex = k2.load_texture_from_bytes(#load("assets/background.png"))
	bat_tex = k2.load_texture_from_bytes(#load("assets/bat2.png"))

	hit_sfx = k2.load_audio_clip_from_bytes(#load("assets/hit.wav"))
	miss_sfx = k2.load_audio_clip_from_bytes(#load("assets/miss.wav"))
	hurt_sfx = k2.load_audio_clip_from_bytes(#load("assets/hurt.wav"))
	special_sfx = k2.load_audio_clip_from_bytes(#load("assets/special.wav"))

	music = k2.create_sound(k2.load_audio_clip_from_bytes(#load("assets/music.ogg")))
	k2.set_sound_loop(music, true)
	k2.play_sound(music)
}

step :: proc() -> bool {
	if !k2.update() do return false

	dt := k2.get_frame_time()
	dir := read_dir()
	confirm := k2.key_went_down(.Enter) || pad(.Right_Face_Down) || pad(.Middle_Face_Right)

	swipe -= dt
	hurt -= dt

	if hp > 0 {
		time += dt
		spawn -= dt
		stun -= dt
		if spawn <= 0 {
			append(&foes, rand.choice([]f32{-MID, MID}))
			// Faster spawns, with an irregular rhythm so you can't autopilot
			spawn = max(0.18, 0.8 - time * 0.015) * rand.float32_range(0.8, 1.2)
		}
		speed := min(300 + time * 10, 750)
		for &f in foes do f -= math.sign(f) * speed * dt

		if dir != 0 && stun <= 0 {
			facing = dir
			swipe = 0.15
			hit := false
			for f, i in foes {
				if f * dir < 0 do continue
				if abs(f) < 200 {
					kill(i)
					combo += 1
					score += 100 + combo * 10
					charge = min(charge + 1, 20)
					hit = true
					k2.play_audio_clip(hit_sfx)
				}
				break
			}
			if !hit {
				combo = 0
				stun = 0.4 // whiff = punishment
				k2.play_audio_clip(miss_sfx)
			}
		}

		if len(foes) > 0 && abs(foes[0]) < 75 {
			append(&corpses, Corpse{x = foes[0], dir = math.sign(foes[0]), bite = true})
			ordered_remove(&foes, 0)
			hp -= 1
			hurt = 0.3
			k2.play_audio_clip(hurt_sfx)
			combo = 0
		}

		if charge == 20 && confirm {
			score += len(foes) * 500
			for len(foes) > 0 do kill(0)
			charge = 0
			k2.play_audio_clip(special_sfx)
		}
	} else if confirm {
		hp, score, combo, charge = 3, 0, 0, 0
		time, spawn, stun, swipe, hurt = 0, 0, 0, 0, 0
		clear(&foes)
		clear(&corpses)
	}

	rumble: f32 = hurt > 0 ? 0.8 : 0
	k2.set_gamepad_vibration(0, rumble, rumble)

	k2.clear(k2.BLACK)
	draw(background_tex, MID, 360, MID * 2, 720)

	// Player: breathes, lunges on swipe, shakes when bitten, flattens on death
	t := max(swipe, 0) / 0.15 // 1 -> 0
	breath := f32(math.sin(k2.get_time() * 6)) * 3
	x := MID + facing * t * 40 + (hurt > 0 ? rand.float32_range(-10, 10) : 0)
	w := 100 + t * 25 - breath
	h := 140 - t * 15 + breath
	tint := hurt > 0 ? k2.RED : stun > 0 ? k2.GRAY : k2.WHITE
	if hp <= 0 do w, h = 160, 50
	draw(player_tex, x, FLOOR - h / 2, w, h, facing < 0, facing * t * 0.25, tint)

	// Swipe: a bat swinging from top to bottom
	if swipe > 0 {
		angle := 0.7 - t * 1.6
		source := k2.get_texture_rect(bat_tex)
		if facing < 0 {
			angle = math.PI - angle
			source.h = -source.h // mirror, so the bat isn't upside down
		}
		// {110, 40} is the size on screen, -50 is how far the handle sits from her center
		k2.draw_texture_fit(bat_tex, source, {MID, FLOOR - 70, 110, 40}, {-50, 20}, angle)
	}

	// Foes hop as they walk
	for f in foes {
		hop := abs(math.sin(f * 0.03)) * 12
		draw(enemy_tex, MID + f, FLOOR - 70 - hop, 100, 140, f > 0, math.sin(f * 0.03) * 0.08)
	}

	#reverse for &c, i in corpses {
		c.t += dt * 3 // lasts 1/3 of a second
		if c.t >= 1 {
			unordered_remove(&corpses, i)
			continue
		}
		color := k2.WHITE
		color.a = u8(255 * (1 - c.t))
		if c.bite { // lunges at you and balloons up
			draw(enemy_tex, MID + c.x * (1 - c.t), FLOOR - 70, 100 + c.t * 120, 140 + c.t * 120, c.dir > 0, -c.dir * c.t * 0.5, color)
		} else { // yeeted into orbit, spinning
			size := 1 - c.t * 0.5
			draw(enemy_tex, MID + c.x + c.dir * c.t * 350, FLOOR - 70 - math.sin(c.t * 2) * 250, 100 * size, 140 * size, c.dir > 0, c.dir * c.t * 12, color)
		}
	}

	for i in 0 ..< hp do draw(heart_tex, f32(38 + i * 50), 38, 36, 36)
	k2.draw_text(fmt.tprint(score), {560, 15}, 60, k2.WHITE)
	k2.draw_text(fmt.tprint(combo, "COMBO"), {1000, 100}, 50, k2.YELLOW)
	k2.draw_rect({340, 630, f32(charge) * 30, 30}, charge == 20 ? k2.YELLOW : k2.ORANGE)
	if hp <= 0 do k2.draw_text("MURISTE :(. PRESIONA 'ENTER / START'", {290, 220}, 50, k2.WHITE)

	k2.present()
	free_all(context.temp_allocator)
	return true
}

shutdown :: proc() {
	delete(foes)
	delete(corpses)
	k2.set_gamepad_vibration(0, 0, 0)
	k2.shutdown()
}

// Desktop entry point (`odin run .`)
main :: proc() {
	init()
	for step() {}
	shutdown()
}
