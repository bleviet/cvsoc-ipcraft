--------------------------------------------------------------------------------
-- ddr3_test_master_core: the hand-written part of ddr3_test_master.
--
-- Walks through a memory region one 32-bit word at a time. Word N holds
-- PATTERN + N: in WRITE mode the master writes it, in VERIFY mode it reads the
-- word back and counts the differences. No bursts, to keep the bus easy to read.
--
--   IDLE --START--> WRITE ----------------------+--> IDLE (DONE = 1)
--              \--> READ --> READ_WAIT --(next)-+
--
-- An Avalon master must hold a request until a cycle with waitrequest low, and
-- waitrequest says nothing while no request is active. So a request is raised
-- together with the state that waits for it, never one cycle later.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.ddr3_test_master_pkg.all;

entity ddr3_test_master_core is
  port (
    -- Clock and reset
    clk : in std_logic;
    rst : in std_logic;

    -- Register interface (record-based)
    regs_in  : in  t_regs_sw2hw; -- SW-writable registers (from bus wrapper)
    regs_out : out t_regs_hw2sw; -- HW status and event pulses (to bus wrapper)

    -- mem (MASTER)
    avm_address       : out std_logic_vector(31 downto 0);
    avm_read          : out std_logic;
    avm_write         : out std_logic;
    avm_byteenable    : out std_logic_vector(3 downto 0);
    avm_writedata     : out std_logic_vector(31 downto 0);
    avm_readdata      : in  std_logic_vector(31 downto 0);
    avm_readdatavalid : in  std_logic;
    avm_waitrequest   : in  std_logic
  );
end entity ddr3_test_master_core;

architecture rtl of ddr3_test_master_core is

  type t_state is (S_IDLE, S_WRITE, S_READ, S_READ_WAIT);

  signal state       : t_state := S_IDLE;
  signal start_clear : std_logic := '0';
  signal running     : std_logic := '0';
  signal done        : std_logic := '0';
  signal error_count : unsigned(15 downto 0) := (others => '0');

  signal write_req : std_logic := '0';
  signal read_req  : std_logic := '0';
  signal address   : unsigned(31 downto 0) := (others => '0');
  signal data      : unsigned(31 downto 0) := (others => '0'); -- PATTERN + N
  signal remaining : unsigned(31 downto 0) := (others => '0'); -- words after this one

begin

  avm_address    <= std_logic_vector(address);
  avm_writedata  <= std_logic_vector(data);
  avm_byteenable <= (others => '1');
  avm_write      <= write_req;
  avm_read       <= read_req;

  regs_out.ctrl_clear.start_clear <= start_clear;
  regs_out.ctrl_val.running       <= running;
  regs_out.status.done            <= done;
  regs_out.status.error           <= '1' when error_count /= 0 else '0';
  regs_out.status.error_count     <= std_logic_vector(error_count);

  p_fsm : process (clk)
    variable v_word_done : boolean;
  begin
    if rising_edge(clk) then
      start_clear <= '0';
      v_word_done := false;

      case state is
        when S_IDLE =>
          -- START falls one cycle after start_clear, so do not see it twice.
          if regs_in.ctrl.start = '1' and start_clear = '0' then
            start_clear <= '1';
            error_count <= (others => '0');
            address     <= unsigned(regs_in.base_addr.value);
            data        <= unsigned(regs_in.pattern.value);
            remaining   <= unsigned(regs_in.length.words) - 1;

            if unsigned(regs_in.length.words) = 0 then
              done <= '1';
            else
              done    <= '0';
              running <= '1';
              if regs_in.ctrl.mode = '0' then
                state     <= S_WRITE;
                write_req <= '1';
              else
                state    <= S_READ;
                read_req <= '1';
              end if;
            end if;
          end if;

        when S_WRITE =>
          v_word_done := avm_waitrequest = '0';

        when S_READ =>
          -- Drop the request when it is accepted, or the word is read twice.
          if avm_waitrequest = '0' then
            read_req <= '0';
            state    <= S_READ_WAIT;
          end if;

        when S_READ_WAIT =>
          if avm_readdatavalid = '1' then
            if unsigned(avm_readdata) /= data and error_count /= x"FFFF" then
              error_count <= error_count + 1;
            end if;
            v_word_done := true;
          end if;
      end case;

      if v_word_done then
        if remaining = 0 then
          write_req <= '0';
          running   <= '0';
          done      <= '1';
          state     <= S_IDLE;
        else
          remaining <= remaining - 1;
          address   <= address + 4;
          data      <= data + 1;
          if state = S_READ_WAIT then
            read_req <= '1';
            state    <= S_READ;
          end if;
        end if;
      end if;

      if rst = '1' then
        state       <= S_IDLE;
        start_clear <= '0';
        write_req   <= '0';
        read_req    <= '0';
        running     <= '0';
        done        <= '0';
        error_count <= (others => '0');
      end if;
    end if;
  end process;

end architecture rtl;
