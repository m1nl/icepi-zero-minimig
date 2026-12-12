------------------------------------------------------------------------------
------------------------------------------------------------------------------
--                                                                          --
-- Copyright (c) 2008-2011 Tobias Gubener                                   --
-- Subdesign fAMpIGA by TobiFlex                                            --
--                                                                          --
-- This source file is free software: you can redistribute it and/or modify --
-- it under the terms of the GNU General Public License as published        --
-- by the Free Software Foundation, either version 3 of the License, or     --
-- (at your option) any later version.                                      --
--                                                                          --
-- This source file is distributed in the hope that it will be useful,      --
-- but WITHOUT ANY WARRANTY; without even the implied warranty of           --
-- MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the            --
-- GNU General Public License for more details.                             --
--                                                                          --
-- You should have received a copy of the GNU General Public License        --
-- along with this program.  If not, see <http://www.gnu.org/licenses/>.    --
--                                                                          --
------------------------------------------------------------------------------
------------------------------------------------------------------------------
-- Modifications by Alastair M. Robinson to work with a cheap
-- Ebay Cyclone III board.
------------------------------------------------------------------------------
-- Modifications by Mateusz Nalewajski to support USB HID softcore
-- and AUX-SPI interface to handle external HID events.
------------------------------------------------------------------------------

library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;

entity cfide is
	generic (
		spimux : integer := 0;
		havespirtc : integer := 0;
		haveiec : integer := 0;
		havereconfig : integer := 0;
		havecart : integer := 0;
		havevideofilter : integer := 0;
		haveclockport : integer := 0;
		haveamigahost : integer := 0;
		haveaudio : integer := 0;
		haveusbhid : integer := 0;
		haveauxspi : integer := 0;
		haveuart : integer := 0;
		-- keep SPI clock running even when all SPI devices are deselected
		sck_free_running : integer := 1
	);
	port (
		sysclk : in std_logic;
		usbclk  : in std_logic;

		reset_n : in std_logic;

		addr : in std_logic_vector(31 downto 2);
		d : in std_logic_vector(31 downto 0);
		q : out std_logic_vector(31 downto 0);
		req  : in std_logic;
		wr  : in std_logic;
		ack  : buffer std_logic;

		aux_spi_csn : in std_logic;
		aux_spi_clk : in std_logic;
		aux_spi_mosi : in std_logic;

		sd_di : in std_logic;
		sd_cs  : out std_logic_vector(7 downto 0);
		sd_clk  : out std_logic;
		sd_do : out std_logic;
		sd_dimm : in std_logic;	-- for sdcard
		sd_ack  : in std_logic; -- indicates that SPI signal has made it to the wire

		debugTxD : out std_logic;
		debugRxD : in std_logic;

		menu_button : in std_logic := '1';
		scandoubler : out std_logic;
		invertsync : out std_logic;

		audio_ena : out std_logic;
		audio_clear : out std_logic;
		audio_buf : in std_logic;
		audio_amiga : in std_logic;

		vbl_int : in std_logic;
		interrupt : out std_logic;
		c64_keys : in std_logic_vector(63 downto 0) := X"FFFFFFFFFFFFFFFF";
		c64_present : in std_logic := '0';
		amiga_key : out std_logic_vector(15 downto 0);
		amiga_key_stb : out std_logic;
		keyboard_done : in std_logic;
		keyboard_unavailable : in std_logic;

		amiga_addr : in std_logic_vector(7 downto 0);
		amiga_req : in std_logic;
		amiga_ack : out std_logic;
		amiga_wr : in std_logic;
		amiga_d : in std_logic_vector(15 downto 0);
		amiga_q : out std_logic_vector(15 downto 0);

		rtc_q : out std_logic_vector(63 downto 0);
		reconfig : out std_logic;
		iecserial : out std_logic;

		usb_dp : inout std_logic_vector(1 downto 0);
		usb_dn : inout std_logic_vector(1 downto 0);

		usb_connected : out std_logic_vector(1 downto 0);

		joya : out std_logic_vector(11 downto 0);
		joyb : out std_logic_vector(11 downto 0);

		-- 28Mhz signals
		clk_28 : in std_logic;
		tick_in : in std_logic	-- 44.1KHz - makes it easy to keep timer in lockstep with audio.
	);

end cfide;

architecture rtl of cfide is

-- Only connected selects inhibit idle clocks. Bits 0/2/3 are unused;
-- bit 7 is needed only when the SPI RTC is fitted.
function get_spi_select_mask(rtc : integer) return std_logic_vector is
begin
	if rtc=1 then
		return X"F2";
	end if;
	return X"72";
end function;

constant SPI_SELECT_MASK : std_logic_vector(7 downto 0) := get_spi_select_mask(havespirtc);

signal reset : std_logic;

signal uart_clkgen: unsigned(9 downto 0);
signal uart_shift: std_logic_vector(9 downto 0);
signal uart_shiftout: std_logic;
signal uart_txbusy: std_logic;
signal uart_ld: std_logic;

signal aux_spi_data_wr : std_logic_vector(7 downto 0);
signal aux_spi_data_wr_en : std_logic;
signal aux_spi_data_rd : std_logic_vector(7 downto 0);
signal aux_spi_data_rd_start : std_logic;
signal aux_spi_data_rd_ack : std_logic;
signal aux_spi_fifo_empty : std_logic;
signal aux_spi_first_byte : std_logic;
signal aux_spi_data_wr_start : std_logic;

signal aux_spi_shift : std_logic_vector(7 downto 0);
signal aux_spi_clk_r : std_logic_vector(3 downto 0);
signal aux_spi_bit_cnt: integer range 0 to 7 := 0;
signal aux_spi_select : std_logic;
signal aux_spi_csn_r : std_Logic;
signal aux_spi_csn_r_d : std_Logic;
signal aux_spi_csn_r_dd : std_logic;
signal aux_spi_mosi_r : std_Logic;
signal aux_spi_status : std_logic_vector(1 downto 0);

signal platform_select: std_logic;
signal timer_select: std_logic;
signal spi_select: std_logic;
signal platformdata: std_logic_vector(15 downto 0);
signal io_data: std_logic_vector(15 downto 0);

signal sd_out : std_logic_vector(15 downto 0);
signal sd_in : std_logic_vector(15 downto 0);
signal sd_in_shift : std_logic_vector(15 downto 0);
signal sd_di_in : std_logic;
signal shiftcnt : unsigned(13 downto 0);
signal sck : std_logic;
signal scs : std_logic_vector(7 downto 0);
signal sd_busy : std_logic;
signal spi_div : unsigned(8 downto 0);
signal spi_div_zero : std_logic;
signal spi_reload : unsigned(7 downto 0);
signal spi_reload_zero : std_logic;
signal spi_speed : unsigned(7 downto 0);
signal spi_wait : std_logic;
signal spi_wait_d : std_logic;
signal spi_ready : std_logic;
signal spi_idle_clock : std_logic;
signal spi_write_req : std_logic;
signal spi_write_accept : std_logic;
signal spi_data_reg : std_logic;
signal spi_div_enable : std_logic;
signal spi_div_load : std_logic;
signal spi_div_dec : unsigned(8 downto 0);

-- Keep bus qualification out of the divider carry chain.
attribute syn_keep : boolean;
attribute syn_keep of spi_div_dec, spi_div_load, spi_div_enable : signal is true;

signal tick_in_t : std_logic;
signal tick_in_r : std_logic;
signal timecnt : unsigned(23 downto 0);

signal rs232_select : std_logic;
signal rs232data : std_logic_vector(15 downto 0);

signal audio_q : std_logic_vector(15 downto 0);
signal audio_select : std_logic;

signal interrupt_select : std_logic;
signal interrupt_en : std_logic;
signal interrupt_trigger : std_logic;
signal interrupt_level : std_logic;

signal input_select : std_logic;
signal keyboard_q : std_logic_vector(15 downto 0);
signal keyboard_busy : std_logic;
signal keyboard_done_d : std_logic;
signal keyboard_busy_sync : std_logic_vector(1 downto 0);
signal joystick_d : std_logic_vector(23 downto 0);

signal amiga_buffer  : std_logic_vector(15 downto 0);
signal amiga_select : std_logic;
signal amiga_req_d : std_logic;

signal vbl_int_d : std_logic;

signal usb_select_0 : std_logic;
signal usbtohost_0 : std_logic_vector(31 downto 0);

signal usb_select_1 : std_logic;
signal usbtohost_1 : std_logic_vector(31 downto 0);

signal usb_load_select : std_logic;
signal usb_load_ack : std_logic;

signal usb_joya_en : std_logic;
signal usb_joyb_en : std_logic;

signal usb_joya : std_logic_vector(11 downto 0);
signal usb_joyb : std_logic_vector(11 downto 0);

signal usb_report_req : std_logic_vector(1 downto 0);

signal ack_28m : std_logic;

signal rtc_select : std_logic;
signal reconfigpresent : std_logic;
signal spirtcpresent : std_logic;
signal iecpresent : std_logic;
signal cartpresent : std_logic;
signal videofilterpresent : std_logic;
signal clockportpresent : std_logic;
signal audiopresent : std_logic;
signal amigahostpresent : std_logic;
signal usbhidpresent : std_logic;
signal auxspipresent : std_logic;
signal uartpresent : std_logic;

component circular_fifo
generic (
	WIDTH : integer := 8;
	DEPTH : integer := 16;
	FLAG_WIDTH : integer := 1
);
port (
	clk   : in std_logic;
	rst   : in std_logic;
	wr_en : in std_logic;
	din   : in std_logic_vector(WIDTH-1 downto 0);
	rd_ack : in std_logic;
	dout  : out std_logic_vector(WIDTH-1 downto 0);
	empty : out std_logic;
	flag_in : in std_logic_vector(FLAG_WIDTH-1 downto 0);
	flag_out : out std_logic_vector(FLAG_WIDTH-1 downto 0)
);
end component;

begin

reset <= not reset_n;

-- Peripheral registers (LSB)
q(15 downto 0) <=
	io_data when rs232_select='1' or spi_select='1' else
	std_logic_vector(timecnt(15 downto 0)) when timer_select='1' else
	audio_q when audio_select='1' else
	keyboard_q when input_select='1' else
	amiga_buffer when amiga_select='1' else
	(15 downto 9 => '0') & aux_spi_data_rd_start & aux_spi_data_rd when aux_spi_select='1' else
	usbtohost_0(15 downto 0) when usb_select_0='1' else
	usbtohost_1(15 downto 0) when usb_select_1='1' else
	platformdata;

-- Peripheral registers (MSB)
q(31 downto 16) <=
	(x"00" & std_logic_vector(timecnt(23 downto 16))) when timer_select='1' else
	(aux_spi_status & (13 downto 0 => '0')) when aux_spi_select='1' else
	((15 downto 1 => '0') & keyboard_busy_sync(1)) when input_select='1' else
	usbtohost_0(31 downto 16) when usb_select_0='1' else
	usbtohost_1(31 downto 16) when usb_select_1='1' else
	(others => '0');

spirtcpresent <= '1' when havespirtc=1 else '0';
iecpresent <= '1' when haveiec=1 else '0';
reconfigpresent <= '1' when havereconfig=1 else '0';
cartpresent <= '1' when havecart=1 else '0';
videofilterpresent <= '1' when havevideofilter=1 else '0';
clockportpresent <= '1' when haveclockport=1 else '0';
audiopresent <= '1' when haveaudio=1 else '0';
amigahostpresent <= '1' when haveamigahost=1 else '0';
usbhidpresent <= '1' when haveusbhid=1 else '0';
auxspipresent <= '1' when haveauxspi=1 else '0';
uartpresent <= '1' when haveuart=1 else '0';

platformdata <= "00" & uartpresent & auxspipresent & usbhidpresent & amigahostpresent & audiopresent & videofilterpresent & cartpresent & c64_present & clockportpresent & iecpresent & reconfigpresent & spirtcpresent & "1" & menu_button;

io_data <= sd_in;

process (sysclk)
begin
	if rising_edge(sysclk) then
		ack <= '0';
		if req='1' then
			if spi_select='1' then
				if spi_ready='1' then
					ack <= '1';
				end if;
			elsif usb_load_select='1' and wr='1' then
				ack <= usb_load_ack;
			elsif wr='0' then
				ack <= '1';
			elsif rs232_select='1' or input_select='1' or audio_select='1' or platform_select='1' or rtc_select='1' then
				ack <= ack_28m;
			else
				ack <= '1';
			end if;
		end if;
	end if;
end process;

process (clk_28)
begin
	if rising_edge(clk_28) then
		ack_28m <= '0';
		if req='1' then
			if rs232_select='1' then
				if uart_txbusy='0' then
					ack_28m <= '1';
				end if;
			else
				ack_28m <= '1';
			end if;
		end if;
	end if;
end process;

sd_in(15 downto 8) <= (others=>'0');
sd_in(7 downto 0) <= sd_in_shift(7 downto 0);

audio_q <= X"000" & "00" & audio_amiga & audio_buf;

spi_select <= '1' when addr(27)='1' and addr(7 downto 4)=X"E" else '0';
rs232_select <= uartpresent when addr(27)='1' and addr(7 downto 4)=X"F" else '0';
timer_select <= '1' when addr(27)='1' and addr(7 downto 4)=X"D" else '0';
platform_select <= '1' when addr(27)='1' and addr(7 downto 4)=X"C" else '0';
interrupt_select <='1' when addr(27)='1' and addr(7 downto 4)=X"A" else '0';
input_select <='1' when addr(27)='1' and addr(7 downto 4)=X"9" else '0';
audio_select <= audiopresent when addr(27)='1' and addr(7 downto 4)=X"B" else '0';
amiga_select <= amigahostpresent when addr(27)='1' and addr(7 downto 4)=X"8" else '0';
rtc_select <= spirtcpresent when addr(27)='1' and addr(7 downto 4)=X"7" else '0';
usb_select_0 <= usbhidpresent when addr(27)='1' and addr(7 downto 4)=X"6" else '0';
usb_select_1 <= usbhidpresent when addr(27)='1' and addr(7 downto 4)=X"5" else '0';
aux_spi_select <= auxspipresent when addr(27)='1' and addr(7 downto 4)=X"4" else '0';

-- USB loader at CPU addresses 0x0fffff30 and 0x0fffff34. The 832 bridge
-- XORs the address with 0x00680000 before passing it to cfide.
usb_load_select <= usbhidpresent when addr(31 downto 4)=x"0f97ff3" and addr(3)='0' else '0';

-- RTC handling at 0fffff70
process (clk_28, reset_n)
begin
	if reset_n='0' then
		rtc_q <= (others=>'0');

	elsif rising_edge(clk_28) then
		if rtc_select='1' and req='1' and ack_28m='0' and wr='1' then
			case addr(3 downto 2) is
				when "00" =>
					rtc_q(63 downto 48) <= d(15 downto 0);
				when "01" =>
					rtc_q(47 downto 32) <= d(15 downto 0);
				when "10" =>
					rtc_q(31 downto 16) <= d(15 downto 0);
				when "11" =>
					rtc_q(15 downto 0) <= d(15 downto 0);
				when others =>
					null;
			end case;
		end if;
	end if;
end process;

-- Amiga interface at 0fffff80
gen_amiga : if haveamigahost=1 generate
begin

process (sysclk)
begin
	if rising_edge(sysclk) then
		amiga_ack <= '0';

		if amiga_req='1' then
			if amiga_wr='1' then
				amiga_buffer <= amiga_d;
			end if;
		end if;

		if amiga_select='1' and req='1' and ack='0' then
			if amiga_req='1' then
				amiga_ack <= '1';
			end if;
			if wr='1' then
				amiga_buffer <= d(15 downto 0);
			end if;
		end if;
	end if;
end process;

amiga_q <= amiga_buffer;
end generate;

gen_noamiga : if haveamigahost=0 generate
begin
amiga_ack <= amiga_req;
amiga_q <= (others => '0');
end generate;

-- C64 Keyboard handling at 0fffff90
process (clk_28, reset_n)
begin
	if reset_n='0' then
		amiga_key <= (others => '0');
		amiga_key_stb <= '0';
		joystick_d <= (others => '0');
		keyboard_busy <= '0';
		keyboard_done_d <= '0';

	elsif rising_edge(clk_28) then
		amiga_key_stb <= '0';
		keyboard_done_d <= keyboard_done;

		if keyboard_unavailable='1' or keyboard_done /= keyboard_done_d then
			keyboard_busy <= '0';
		end if;

		if input_select='1' and req='1' and ack_28m='0' and wr='1' then
			case addr(3 downto 2) is
				when "00" =>
					amiga_key <= d(15 downto 0);
					amiga_key_stb <= '1';
					if d(15 downto 14)="10" and keyboard_unavailable='0' then
						keyboard_busy <= '1';
					end if;
				when "01" =>
					joystick_d(11 downto 0) <= d(11 downto 0);
				when "10" =>
					joystick_d(23 downto 12) <= d(11 downto 0);
				when others =>
					null;
			end case;
		end if;
	end if;
end process;

-- Keyboard status crosses from clk_28 into the host register clock domain.
process (sysclk, reset_n)
begin
	if reset_n='0' then
		keyboard_busy_sync <= (others => '0');
	elsif rising_edge(sysclk) then
		keyboard_busy_sync <= keyboard_busy_sync(0) & keyboard_busy;
	end if;
end process;

keyboard_q <= X"FFFF" when c64_present='0' else
	c64_keys(63 downto 48) when addr(3 downto 2)="00" else
	c64_keys(47 downto 32) when addr(3 downto 2)="01" else
	c64_keys(31 downto 16) when addr(3 downto 2)="10" else
	c64_keys(15 downto  0) when addr(3 downto 2)="11";

-- Interrupt handling at 0fffffa0
-- Read access clears pending edge events and disables interrupt delivery.
-- Level requests clear when the corresponding peripheral is serviced.
-- Write access to this range will either enable or disable interrupt
process (sysclk, reset_n)
begin
	if reset_n='0' then
		amiga_req_d <= '0';
		vbl_int_d <= '0';

		interrupt_en <= '0';
		interrupt_trigger <= '0';

	elsif rising_edge(sysclk) then
		if interrupt_select='1' and req='1' and ack='0' then
			if wr='1' then
				interrupt_en <= d(0);
			else
				interrupt_en <= '0';
				interrupt_trigger <= '0';
			end if;
		end if;

		if amigahostpresent='1' then
			amiga_req_d <= amiga_req;
			if amiga_req='1' and amiga_req_d='0' then
				interrupt_trigger <= '1';
			end if;
		end if;

		if c64_present='1' then
			vbl_int_d <= vbl_int;
			if vbl_int='1' and vbl_int_d='0' then
				interrupt_trigger <= '1';
			end if;
		end if;

		if usbhidpresent='1' then
			if usb_report_req /= (usb_report_req'range => '0') then
				interrupt_trigger <= '1';
			end if;
		end if;
	end if;
end process;

-- Sample level requests independently of the acknowledged edge-event latch.
process (sysclk, reset_n)
begin
	if reset_n='0' then
		interrupt_level <= '0';
	elsif rising_edge(sysclk) then
		interrupt_level <= auxspipresent and not aux_spi_fifo_empty;
	end if;
end process;

interrupt <= interrupt_en and (interrupt_trigger or interrupt_level);

-- Eight slots hold up to seven pending bytes, enough for one AUX HID report.
fifo_inst : circular_fifo
generic map (
	WIDTH => 8,
	DEPTH => 16,
	FLAG_WIDTH => 1
)
port map (
	clk   => sysclk,
	rst   => reset,
	wr_en => aux_spi_data_wr_en,
	din   => aux_spi_data_wr,
	rd_ack => aux_spi_data_rd_ack,
	dout  => aux_spi_data_rd,
	empty => aux_spi_fifo_empty,
	flag_in(0) => aux_spi_data_wr_start,
	flag_out(0) => aux_spi_data_rd_start
);

-- The sideband flag marks the first byte of each CS transaction.
aux_spi_data_wr <= aux_spi_shift;

process (sysclk, reset_n)
begin
	if reset_n='0' then
		aux_spi_data_wr_en <= '0';
		aux_spi_data_rd_ack <= '0';
		aux_spi_status <= (others => '0');
		aux_spi_bit_cnt <= 0;
		aux_spi_csn_r_d <= '1';
		aux_spi_csn_r_dd <= '1';
		aux_spi_first_byte <= '1';
		aux_spi_data_wr_start <= '0';

	elsif rising_edge(sysclk) then
		aux_spi_clk_r <= aux_spi_clk_r(2 downto 0) & aux_spi_clk;
		aux_spi_csn_r <= aux_spi_csn;
		aux_spi_csn_r_d <= aux_spi_csn_r;
		aux_spi_csn_r_dd <= aux_spi_csn_r_d;
		aux_spi_mosi_r <= aux_spi_mosi;

		aux_spi_data_wr_en <= '0';
		aux_spi_data_rd_ack <= '0';

		-- Match CS boundary detection to the delayed SCLK edge detector,
		-- so a new CS assertion cannot mark the preceding transaction's tail.
		if aux_spi_csn_r_d='0' and aux_spi_csn_r_dd='1' then
			aux_spi_first_byte <= '1';
		end if;

		if aux_spi_select='1' and req='1' and ack='0' then
			-- Stay busy until the final byte has been committed to the FIFO.
			if aux_spi_csn_r='0' or aux_spi_bit_cnt/=0 or aux_spi_data_wr_en='1' then
				aux_spi_status(1) <= '1';
			else
				aux_spi_status(1) <= '0';
			end if;

			aux_spi_status(0) <= not aux_spi_fifo_empty;
			aux_spi_data_rd_ack <= not aux_spi_fifo_empty;
		end if;

		if aux_spi_csn_r='1' and aux_spi_clk_r="0000" then
			-- Pending falling edges have drained; discard any partial byte.
			aux_spi_bit_cnt <= 0;

		elsif aux_spi_clk_r="1100" and (aux_spi_csn_r='0' or aux_spi_bit_cnt/=0) then  -- CPOL=0 CPHA=1
			aux_spi_shift <= aux_spi_shift(6 downto 0) & aux_spi_mosi_r;

			if aux_spi_bit_cnt=7 then
				aux_spi_bit_cnt <= 0;
				aux_spi_data_wr_start <= aux_spi_first_byte;
				aux_spi_first_byte <= '0';
				aux_spi_data_wr_en <= '1';
			else
				aux_spi_bit_cnt <= aux_spi_bit_cnt + 1;
			end if;
		end if;
	end if;
end process;

---------------------------------
-- Platform specific registers --
---------------------------------
process (clk_28, reset_n)
begin
	if reset_n='0' then
		scandoubler <= '0';
		invertsync <= '0';
		iecserial <= '0';
		reconfig <= '0';
		audio_clear <= '0';
		audio_ena <= '0';

	elsif rising_edge(clk_28) then
		if req='1' and ack_28m='0' and wr='1' then
			if platform_select='1' then	-- Write to platform registers
				scandoubler <= d(0);
				invertsync <= d(1);
				if (reconfigpresent='1') then
					reconfig <= d(3);
				end if;
				if (iecpresent='1') then
					iecserial <= d(4);
				end if;
			end if;
			if audio_select='1' then
				audio_clear <= d(1);
				audio_ena <= d(0);
			end if;
		end if;
	end if;
end process;

-----------------------------------------------------------------
-- SPI-Interface
-----------------------------------------------------------------
-- Unconnected/disabled selects stay inactive, so their state can be pruned
-- even when cfide is synthesized as a separate module.
sd_cs <= NOT (scs and SPI_SELECT_MASK);

sd_clk <= NOT sck;
sd_do <= sd_out(15);
sd_busy <= shiftcnt(13);

-- sd_clk is shared by SD, OSD, IDE/floppy and optional RTC. Free-run when
-- all connected selects are inactive. Before a write, finish the idle high
-- half-cycle, then park SCK high before asserting CS.
spi_idle_clock <= '1' when sck_free_running/=0 and (scs and SPI_SELECT_MASK)=X"00" else '0';

-- Reload only bits 8..1, preserving the current divider phase in bit 0.
spi_reload <= spi_speed + 4 when spimux=1 and scs(1)='1' else spi_speed;
spi_reload_zero <= '1' when spi_reload=0 and spi_div(0)='0' else '0';

spi_ready <= '1' when sd_busy='0' and (spi_idle_clock='0' or wr='0' or (sck='0' and spi_div_zero='1')) else '0';
spi_write_req <= spi_select and req and not ack and wr;
spi_write_accept <= spi_write_req and spi_ready;
spi_data_reg <= '1' when addr(3 downto 2)="00" else '0';

-- An accepted DATA write reloads the divider. Other writes hold its phase.
-- With no accepted write, terminal count takes priority over spi_wait.
spi_div_enable <= spi_data_reg when spi_write_accept='1' else
                  spi_div_zero or not spi_wait;

-- Free-running writes can only be accepted at terminal count. Only a
-- non-idle DATA write can force an early reload, independent of SCK.
spi_div_load <= spi_div_zero or
                (spi_write_req and spi_data_reg and not sd_busy and not spi_idle_clock);
spi_div_dec <= spi_div - 1;

PROCESS (sysclk, reset_n, scs, sd_di, sd_dimm) BEGIN
	IF scs(1)='0' and (havespirtc/=1 or scs(7)='0') THEN
		sd_di_in <= sd_di;
	ELSE
		sd_di_in <= sd_dimm;
	end if;

	if reset_n='0' then
		shiftcnt <= (others => '0');
		spi_div <= (others => '0');
		spi_div_zero <= '1';
		scs <= (others => '0');
		sck <= '0';
		if sck_free_running/=0 then
			spi_speed <= X"EF"; -- safe ~119 kHz before either firmware sets its divider
		else
			spi_speed <= "00000000";
		end if;
		spi_wait <= '0';
		spi_wait_d <= '0';
		sd_out<=(others=>'1');
		sd_in_shift<=(others=>'0');

	elsif rising_edge(sysclk) then
		spi_wait_d<=spi_wait;

		if spi_wait_d='1' and sd_ack='1' then -- Unpause SPI as soon as the IO controller has written to the MUX
			spi_wait<='0';
		end if;

		if spi_div_enable='1' then
			if spi_div_load='1' then
				spi_div(8 downto 1) <= spi_reload;
				spi_div_zero <= spi_reload_zero;
			else
				spi_div <= spi_div_dec;
				if spi_div=1 then
					spi_div_zero <= '1';
				else
					spi_div_zero <= '0';
				end if;
			end if;
		end if;

		IF spi_write_accept='1' THEN
			case addr(3 downto 2) is
				when "10" => -- 8
					spi_speed <= unsigned(d(7 downto 0));
				when "01" => -- 4
					scs(0) <= not d(0);
					IF d(7)='1' THEN
						scs(7) <= not d(0);
					end if;
					IF d(6)='1' THEN
						scs(6) <= not d(0);
					end if;
					IF d(5)='1' THEN
						scs(5) <= not d(0);
					end if;
					IF d(4)='1' THEN
						scs(4) <= not d(0);
					end if;
					IF d(3)='1' THEN
						scs(3) <= not d(0);
					end if;
					IF d(2)='1' THEN
						scs(2) <= not d(0);
					end if;
					IF d(1)='1' THEN
						scs(1) <= not d(0);
					end if;
				when "00" => -- 0
--					ELSE							--DA4000
					if scs(1)='1' THEN -- Wait for io component to propagate signals.
						spi_wait<='1'; -- Only wait if SPI needs to go through the MUX
					end if;
					IF scs(6)='1' THEN		-- SPI direkt Mode
						shiftcnt <= "10111111111111";
						sd_out <= X"FFFF";
					ELSE
						shiftcnt <= "10000000000111";
						sd_out(15 downto 8) <= d(7 downto 0);
					end if;
					sck <= '1';
				when others =>
					null;
			end case;
		ELSE
			IF spi_div_zero='1' THEN
				if scs(1)='1' THEN -- Wait for io component to propagate signals.
					spi_wait<='1'; -- Only wait if SPI needs to go through the MUX
				end if;
				IF sd_busy='1' THEN
					IF sck='0' THEN
						IF shiftcnt(12 downto 0)/="0000000000000" THEN
							sck <='1';
						end if;
						shiftcnt <= shiftcnt-1;
						sd_out <= sd_out(14 downto 0)&'1';
					ELSE
						sck <='0';
						sd_in_shift <= sd_in_shift(14 downto 0)&sd_di_in;
					end if;
				elsif spi_idle_clock='1' then
					sck <= not sck;
					sd_out <= (others=>'1'); -- no command start bit on idle MOSI
					-- Do not shift receive data: idle clocks must not overwrite RDSPI.
				end if;
			end if;
		end if;
	end if;
END PROCESS;

-----------------------------------------------------------------
-- Simple UART only TxD
-----------------------------------------------------------------
debugTxD <= not uart_shiftout;
uart_txbusy <= '0' when uart_shift="0000000000" else '1';

process(clk_28, reset_n)
	constant CLKGEN_28_115 : unsigned(9 downto 0) := "0011110110";
begin
	if reset_n='0' then
		uart_shiftout <= '0';
		uart_shift <= "0000000000";
		uart_clkgen <= CLKGEN_28_115;

	elsif rising_edge(clk_28) then
		if req='1' and ack_28m='0' and rs232_select='1' and uart_txbusy='0' then
			uart_shift <= '1' & d(7 downto 0) & '0';			--STOP,MSB...LSB, START
		end if;

		if uart_clkgen /= 0 then
			uart_clkgen <= uart_clkgen - 1;
		else
--			uart_clkgen <= "1111011001";--985;		--113.5MHz/115200
			uart_clkgen <= CLKGEN_28_115;--246;		--28.36MHz/115200
			uart_shiftout <= not uart_shift(0) and uart_txbusy;
			uart_shift <= '0' & uart_shift(9 downto 1);
		end if;
	end if;
end process;

-----------------------------------------------------------------
-- Timer
-----------------------------------------------------------------
process(clk_28, reset_n)
begin
	if reset_n='0' then
		tick_in_t <= '0';

	elsif rising_edge(clk_28) and tick_in='1' then
		tick_in_t <= not tick_in_t;
	end if;
end process;

process(sysclk, reset_n)
begin
	if reset_n='0' then
		timecnt   <= to_unsigned(0, timecnt'length);
		tick_in_r <= '0';

	elsif rising_edge(sysclk) and tick_in_r /= tick_in_t then
		timecnt   <= timecnt + 1;
		tick_in_r <= tick_in_t;
	end if;
end process;

-----------------------------------------------------------------
-- Combined joystick logic
-----------------------------------------------------------------
joya <= usb_joya when usb_joya_en='1' else not joystick_d(11 downto 0);
joyb <= usb_joyb when usb_joyb_en='1' else not joystick_d(23 downto 12);

-----------------------------------------------------------------
-- USB
-----------------------------------------------------------------
gen_usbhid : if haveusbhid=1 generate
begin
	usbhid : block
		signal usb_dp_o  : std_logic_vector(1 downto 0);
		signal usb_dn_o  : std_logic_vector(1 downto 0);
		signal usb_oe : std_logic_vector(1 downto 0);

		signal report_type : std_logic_vector(1 downto 0);
		signal full_report : std_logic;
		signal report_port : std_logic;
		signal connected : std_logic_vector(1 downto 0);

		signal raw_report : std_logic_vector(63 downto 0);
		signal game_l, game_r, game_u, game_d : std_logic_vector(1 downto 0);
		signal game_a, game_b, game_x, game_y, game_sel, game_sta : std_logic_vector(1 downto 0);
		signal game_extra : std_logic_vector(7 downto 0);

		type game_array is array (0 to 1) of std_logic_vector(13 downto 0);
		signal game_input : game_array;
		signal game_active : std_logic_vector(1 downto 0);

		signal usb_typ_0 : std_logic_vector(1 downto 0);
		signal usb_typ_1 : std_logic_vector(1 downto 0);

		signal usb_game_0 : std_logic_vector(13 downto 0);
		signal usb_game_1 : std_logic_vector(13 downto 0);

		signal usb_game_0_combined : std_logic;
		signal usb_game_1_combined : std_logic;

		signal usbreset       : std_logic;
		signal usbreset_sync1 : std_logic;
		signal usbreset_sync2 : std_logic;

		signal upload_pending : std_logic;
		signal upload_begin, upload_run : std_logic;
		signal upload_hold : std_logic := '0';
		signal upload_reset_usb : std_logic_vector(1 downto 0) := "00";
		signal upload_reset_seen : std_logic := '0';
		signal upload_reset_sys : std_logic_vector(1 downto 0);
		signal upload_count : unsigned(11 downto 0);
		signal upload_complete : std_logic;
		signal upload_write : std_logic;
		signal upload_clear_pending, upload_inc_pending : std_logic;

		type sync3_t is array (0 to 1) of std_logic_vector(2 downto 0);
		signal hid_sync           : sync3_t := (others => (others => '0'));
		signal full_report_toggle : std_logic_vector(1 downto 0) := (others => '0');

		signal hid_report_ready_0 : std_logic;
		signal hid_report_ready_1 : std_logic;

		signal hid_report_ack_0 : std_logic;
		signal hid_report_ack_1 : std_logic;

		signal hid_report_0 : std_logic_vector(63 downto 0);
		signal hid_report_1 : std_logic_vector(63 downto 0);
		signal has_payload_0 : std_logic;
		signal has_payload_1 : std_logic;

		component usb_hid_host
			generic (
				PORTS : integer := 2;
				FULL_SPEED : integer := 1;
				MEMORY_FILE : string := "usb_hid_host_rom.mem";
				DUAL_ROM : integer := 0
			);
			port (
				clk : in std_logic;
				reset : in std_logic;
				usb_dm_i : in std_logic_vector(1 downto 0);
				usb_dp_i : in std_logic_vector(1 downto 0);
				usb_dm_o : out std_logic_vector(1 downto 0);
				usb_dp_o : out std_logic_vector(1 downto 0);
				usb_oe : out std_logic_vector(1 downto 0);
				typ : out std_logic_vector(1 downto 0);
				full_report : out std_logic;
				connerr : out std_logic_vector(1 downto 0);
				key_modifiers : out std_logic_vector(7 downto 0);
				key_0 : out std_logic_vector(7 downto 0);
				key_1 : out std_logic_vector(7 downto 0);
				key_2 : out std_logic_vector(7 downto 0);
				key_3 : out std_logic_vector(7 downto 0);
				key_4 : out std_logic_vector(7 downto 0);
				key_5 : out std_logic_vector(7 downto 0);
				mouse_btn : out std_logic_vector(2 downto 0);
				mouse_dx : out signed(7 downto 0);
				mouse_dy : out signed(7 downto 0);
				game_l : out std_logic_vector(1 downto 0);
				game_r : out std_logic_vector(1 downto 0);
				game_u : out std_logic_vector(1 downto 0);
				game_d : out std_logic_vector(1 downto 0);
				game_a : out std_logic_vector(1 downto 0);
				game_b : out std_logic_vector(1 downto 0);
				game_x : out std_logic_vector(1 downto 0);
				game_y : out std_logic_vector(1 downto 0);
				game_sel : out std_logic_vector(1 downto 0);
				game_sta : out std_logic_vector(1 downto 0);
				game_extra : out std_logic_vector(7 downto 0);
				dbg_hid_report : out std_logic_vector(63 downto 0);
				report_port : out std_logic;
				port_connected : out std_logic_vector(1 downto 0);
				rom_b_addr : in std_logic_vector(10 downto 0);
				rom_b_din : in std_logic_vector(7 downto 0);
				rom_b_dout : out std_logic_vector(7 downto 0);
				rom_b_en : in std_logic;
				rom_b_we : in std_logic;
				rom_b_clk : in std_logic
			);
		end component;
	begin
		usb_pins : for i in 0 to 1 generate
			usb_dp(i) <= usb_dp_o(i) when usb_oe(i)='1' else 'Z';
			usb_dn(i) <= usb_dn_o(i) when usb_oe(i)='1' else 'Z';
			game_input(i) <= game_extra(4*i+3 downto 4*i) & game_sta(i) & game_sel(i) &
				game_y(i) & game_x(i) & game_b(i) & game_a(i) & game_d(i) & game_u(i) & game_r(i) & game_l(i);
		end generate;

		usb_game_0 <= game_input(0);
		usb_game_1 <= game_input(1);

		u_usb_hid_host : usb_hid_host
		generic map (
			PORTS => 2,
			FULL_SPEED => 1,
			MEMORY_FILE => "../../rtl/usb_hid_host/rom/usb_hid_host_rom.mem",
			DUAL_ROM => 1
		)
		port map (
			clk => usbclk,
			reset => usbreset,
			usb_dm_i => usb_dn,
			usb_dp_i => usb_dp,
			usb_dm_o => usb_dn_o,
			usb_dp_o => usb_dp_o,
			usb_oe => usb_oe,
			typ => report_type,
			full_report => full_report,
			connerr => open,
			key_modifiers => open,
			key_0 => open,
			key_1 => open,
			key_2 => open,
			key_3 => open,
			key_4 => open,
			key_5 => open,
			mouse_btn => open,
			mouse_dx => open,
			mouse_dy => open,
			game_l => game_l,
			game_r => game_r,
			game_u => game_u,
			game_d => game_d,
			game_a => game_a,
			game_b => game_b,
			game_x => game_x,
			game_y => game_y,
			game_sel => game_sel,
			game_sta => game_sta,
			game_extra => game_extra,
			dbg_hid_report => raw_report,
			report_port => report_port,
			port_connected => connected,
			rom_b_addr => std_logic_vector(upload_count(10 downto 0)),
			rom_b_din => d(7 downto 0),
			rom_b_dout => open,
			rom_b_en => '1',
			rom_b_we => upload_write,
			rom_b_clk => sysclk
		);

		-- The counter stops at 2048. Its low 11 bits address the microcode RAM.
		upload_complete <= upload_count(11);

		-- Only CONTROL bits 1..0 select a command. DATA uses the full byte.
		upload_begin <= '1' when upload_pending='1' and req='1' and
			addr(2)='0' and d(1 downto 0)="01" else '0';
		upload_run <= '1' when upload_pending='1' and req='1' and
			addr(2)='0' and d(1 downto 0)="10" and upload_complete='1' else '0';

		-- Wait for USB to sample reset on BEGIN and release it on RUN.
		-- DATA writes commit on the same sysclk edge that returns the bus ACK.
		usb_load_ack <= '0' when upload_pending='0' else
			(upload_reset_sys(1) and upload_hold) when upload_begin='1' else
			not (upload_reset_sys(1) or upload_hold) when upload_run='1' else '1';
		upload_write <= '1' when reset_n='1' and upload_pending='1' and req='1' and
			ack='0' and addr(2)='1' and upload_hold='1' and
			upload_reset_sys(1)='1' and upload_complete='0' else '0';

		process (sysclk)
		begin
			if rising_edge(sysclk) then
				-- Retain hold across system reset because the BRAM is preserved.
				if reset_n='1' and ack='0' then
					if upload_begin='1' then
						upload_hold <= '1';
					elsif upload_run='1' then
						upload_hold <= '0';
					end if;
				end if;
			end if;
		end process;

		process (sysclk, reset_n)
		begin
			if reset_n='0' then
				upload_count <= (others => '0');
				upload_pending <= '0';
				upload_clear_pending <= '0';
				upload_inc_pending <= '0';
				upload_reset_sys <= "00";
			elsif rising_edge(sysclk) then
				upload_reset_sys <= upload_reset_sys(0) & upload_reset_seen;

				-- The bridge holds the address and data until ACK for both CONTROL and DATA.
				upload_pending <= usb_load_select and req and wr;

				-- The bridge waits for ACK to drop before issuing another request.
				-- Update the pointer one sysclk after BEGIN or a committed RAM write.
				upload_clear_pending <= upload_begin and not ack;
				upload_inc_pending <= upload_write;
				if upload_clear_pending='1' then
					upload_count <= (others => '0');
				elsif upload_inc_pending='1' then
					upload_count <= upload_count + 1;
				end if;
			end if;
		end process;

		process (usbclk)
		begin
			if rising_edge(usbclk) then
				upload_reset_usb <= upload_reset_usb(0) & upload_hold;
				-- Echo the reset sampled by UKP on this edge.
				upload_reset_seen <= upload_reset_usb(1);
			end if;
		end process;

		process (usbclk, reset_n)
		begin
			if reset_n='0' then
				usbreset_sync1 <= '1';
				usbreset_sync2 <= '1';

			elsif rising_edge(usbclk) then
				usbreset_sync1 <= '0';
				usbreset_sync2 <= usbreset_sync1;
			end if;
		end process;

		-- As with the two single-port hosts, firmware reads each report before
		-- the next report on that port. The toggles carry the notifications to sysclk.
		process (usbclk, reset_n)
		begin
			if reset_n='0' then
				full_report_toggle <= (others => '0');
				usb_typ_0 <= "00";
				usb_typ_1 <= "00";
				hid_report_0 <= (others => '0');
				has_payload_0 <= '0';
				hid_report_1 <= (others => '0');
				has_payload_1 <= '0';
				game_active <= (others => '0');

			elsif rising_edge(usbclk) then
				if full_report='1' then
					if report_port='0' then
						full_report_toggle(0) <= not full_report_toggle(0);
						usb_typ_0 <= report_type;
						hid_report_0 <= raw_report;
						has_payload_0 <= connected(0);
						if report_type="11" then
							game_active(0) <= connected(0);
						end if;
					else
						full_report_toggle(1) <= not full_report_toggle(1);
						usb_typ_1 <= report_type;
						hid_report_1 <= raw_report;
						has_payload_1 <= connected(1);
						if report_type="11" then
							game_active(1) <= connected(1);
						end if;
					end if;
				end if;
			end if;
		end process;

		-- 3-stage shift-register sync in sysclk domain; bit(1) xor bit(2) gives a one-cycle set pulse
		process (sysclk, reset_n)
		begin
			if reset_n='0' then
				hid_sync <= (others => (others => '0'));
			elsif rising_edge(sysclk) then
				for i in 0 to 1 loop
					hid_sync(i) <= hid_sync(i)(1 downto 0) & full_report_toggle(i);
				end loop;
			end if;
		end process;

		process (sysclk, reset_n) begin
			if reset_n='0' then
				hid_report_ready_0 <= '0';
				usb_report_req(0) <= '0';

			elsif rising_edge(sysclk) then
				usb_report_req(0) <= '0';

				if hid_sync(0)(1) /= hid_sync(0)(2) then
					hid_report_ready_0 <= '1';
					usb_report_req(0) <= '1';
				elsif hid_report_ack_0='1' then
					hid_report_ready_0 <= '0';
				end if;
			end if;
		end process;

		process (sysclk, reset_n) begin
			if reset_n='0' then
				hid_report_ready_1 <= '0';
				usb_report_req(1) <= '0';

			elsif rising_edge(sysclk) then
				usb_report_req(1) <= '0';

				if hid_sync(1)(1) /= hid_sync(1)(2) then
					hid_report_ready_1 <= '1';
					usb_report_req(1) <= '1';
				elsif hid_report_ack_1='1' then
					hid_report_ready_1 <= '0';
				end if;
			end if;
		end process;

		process (sysclk) begin
			if rising_edge(sysclk) then
				hid_report_ack_0 <= '0';

				if usb_select_0='1' and req='1' and ack='0' then
					if wr='1' then
						case addr(3 downto 2) is
							when "00" =>
								if d(2)='1' then
									hid_report_ack_0 <= '1';
								end if;
							when others =>
								null;
						end case;
					else
						case addr(3 downto 2) is
							when "00" =>
								usbtohost_0(31 downto 16) <= "00" & usb_game_0;
								usbtohost_0(15 downto 3) <= (others => '0');
								usbtohost_0(2 downto 0) <= hid_report_ready_0 & usb_typ_0;
							when "01" | "10" =>
								if has_payload_0='0' then
									usbtohost_0 <= (others => '0');
								elsif addr(3)='0' then
									usbtohost_0 <= hid_report_0(31 downto 0);
								else
									usbtohost_0 <= hid_report_0(63 downto 32);
								end if;
							when others =>
								null;
						end case;
					end if;
				end if;
			end if;
		end process;

		process (sysclk) begin
			if rising_edge(sysclk) then
				hid_report_ack_1 <= '0';

				if usb_select_1='1' and req='1' and ack='0' then
					if wr='1' then
						case addr(3 downto 2) is
							when "00" =>
								if d(2)='1' then
									hid_report_ack_1 <= '1';
								end if;
							when others =>
								null;
						end case;
					else
						case addr(3 downto 2) is
							when "00" =>
								usbtohost_1(31 downto 16) <= "00" & usb_game_1;
								usbtohost_1(15 downto 3) <= (others => '0');
								usbtohost_1(2 downto 0) <= hid_report_ready_1 & usb_typ_1;
							when "01" | "10" =>
								if has_payload_1='0' then
									usbtohost_1 <= (others => '0');
								elsif addr(3)='0' then
									usbtohost_1 <= hid_report_1(31 downto 0);
								else
									usbtohost_1 <= hid_report_1(63 downto 32);
								end if;
							when others =>
								null;
						end case;
					end if;
				end if;
			end if;
		end process;

		usb_joya <= not (
			(usb_game_0(8) or usb_game_0_combined) &
			 usb_game_0(9)  &
			 usb_game_0(13) &
			 usb_game_0(11) &
			 usb_game_0(6)  &
			 usb_game_0(7)  &
			 usb_game_0(5)  &
			 usb_game_0(4)  &
			(usb_game_0(2) or usb_game_0(10)) &
			(usb_game_0(3) or usb_game_0(12)) &
			 usb_game_0(0)  &
			 usb_game_0(1)
		);

		usb_joyb <= not (
			(usb_game_1(8) or usb_game_1_combined) &
			 usb_game_1(9)  &
			 usb_game_1(13) &
			 usb_game_1(11) &
			 usb_game_1(6)  &
			 usb_game_1(7)  &
			 usb_game_1(5)  &
			 usb_game_1(4)  &
			(usb_game_1(2) or usb_game_1(10)) &
			(usb_game_1(3) or usb_game_1(12)) &
			 usb_game_1(0)  &
			 usb_game_1(1)
		);

		usb_joya_en <= game_active(0) and connected(0);
		usb_joyb_en <= game_active(1) and connected(1);

		usb_game_0_combined <= '1' when usb_game_0(7 downto 4)="1111" else '0';
		usb_game_1_combined <= '1' when usb_game_1(7 downto 4)="1111" else '0';

		usb_connected <= connected;

		usbreset <= usbreset_sync2 or upload_reset_usb(1);
	end block;
end generate;

gen_nousbhid : if haveusbhid=0 generate
begin
	usb_load_ack <= '0';
	usb_dp(0) <= 'Z';
	usb_dn(0) <= 'Z';
	usb_dp(1) <= 'Z';
	usb_dn(1) <= 'Z';

	usb_joya_en <= '0';
	usb_joyb_en <= '0';

	usb_joya <= (others => '1');
	usb_joyb <= (others => '1');

	usb_connected(0) <= '0';
	usb_connected(1) <= '0';
end generate;

end;
-- vim: set noexpandtab tabstop=2 shiftwidth=2 softtabstop=0:
